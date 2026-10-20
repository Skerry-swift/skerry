#!/usr/bin/env python3
"""Generate Swift types for the schema.org vocabulary in several code shapes.

Usage: python3 -I gen/gen.py VOCAB.jsonld OUT_DIR [--variants a,b,c,d,e] [--only Type,Type,...]

Variants:
  a  synthesized Codable, one module
  b  encode-only (JSONLDWriter), one module
  c  like b, split into per-domain modules
  d  like b, properties stored in an ordered dictionary behind typed accessors (per struct)
  e  like d, but accessors live once per property on protocol extensions (no flattening)

--only restricts generation to the given types plus everything they reference
(per-site subset generation).
"""
import json, os, re, sys, shutil, collections

SWIFT_KEYWORDS = set("""associatedtype class deinit enum extension fileprivate func import init inout internal let open operator
private precedencegroup protocol public rethrows static struct subscript typealias var break case catch continue default defer do
else fallthrough for guard if in repeat return throw switch where while Any as await false is nil self Self super true try
some any Protocol Type""".split())

# ---------------------------------------------------------------- vocabulary

def ids(v):
    if v is None: return []
    if isinstance(v, dict): return [v['@id']]
    return [x['@id'] for x in v]

def types_of(n):
    t = n['@type']
    return [t] if isinstance(t, str) else t

class Vocab:
    def __init__(self, path):
        graph = json.load(open(path))['@graph']
        self.release_nodes = len(graph)
        keep = []
        self.skipped_pending = 0
        self.skipped_external = 0
        for n in graph:
            i = n['@id']
            if not i.startswith('schema:'):
                self.skipped_external += 1; continue
            if 'https://pending.schema.org' in ids(n.get('schema:isPartOf')):
                self.skipped_pending += 1; continue
            keep.append(n)
        self.nodes = {n['@id'][7:]: n for n in keep}
        self.classes = {k: n for k, n in self.nodes.items() if 'rdfs:Class' in types_of(n)}
        self.props = {k: n for k, n in self.nodes.items() if 'rdf:Property' in types_of(n)}
        def local(lst): return [x[7:] for x in lst if x.startswith('schema:')]
        self.parents = {k: [p for p in local(ids(n.get('rdfs:subClassOf'))) if p in self.classes] for k, n in self.classes.items()}
        self.children = collections.defaultdict(list)
        for k, ps in self.parents.items():
            for p in ps: self.children[p].append(k)
        self.superseded = {}
        for k, n in self.nodes.items():
            s = local(ids(n.get('schema:supersededBy')))
            if s: self.superseded[k] = s[0] if s[0] in self.nodes else None
        self.part = {k: (ids(n.get('schema:isPartOf')) or ['https://schema.org'])[0] for k, n in self.nodes.items()}
        # members of enumerations: nodes whose @type is a class
        self.members = collections.defaultdict(list)
        for k, n in self.nodes.items():
            for t in types_of(n):
                if t.startswith('schema:') and t[7:] in self.classes:
                    self.members[t[7:]].append(k)
        self.prop_domains = {k: [d for d in local(ids(n.get('schema:domainIncludes'))) if d in self.classes] for k, n in self.props.items()}
        self.prop_ranges = {k: local(ids(n.get('schema:rangeIncludes'))) for k, n in self.props.items()}
        self._anc = {}

    def ancestors(self, c):
        if c in self._anc: return self._anc[c]
        out = [c]
        for p in self.parents.get(c, []):
            for a in self.ancestors(p):
                if a not in out: out.append(a)
        self._anc[c] = out
        return out

    def is_a(self, c, root):
        return root in self.ancestors(c)

# Data types: schema.org label -> (Swift type, enum case name)
DATATYPES = {
    'Text': 'String', 'CssSelectorType': 'String', 'XPathType': 'String', 'PronounceableText': 'String', 'DataType': 'String',
    'URL': 'Schema.URL',
    'Date': 'Schema.Date', 'DateTime': 'Schema.DateTime', 'Time': 'Schema.Time',
    'Number': 'Decimal', 'Integer': 'Int', 'Float': 'Double',
    'Boolean': 'Bool',
    'Duration': 'Schema.Duration', 'Quantity': 'Schema.Quantity', 'Distance': 'Schema.Quantity', 'Energy': 'Schema.Quantity', 'Mass': 'Schema.Quantity',
}
CASE_FOR_SWIFT = {'String': 'text', 'Schema.URL': 'url', 'Schema.Date': 'date', 'Schema.DateTime': 'dateTime', 'Schema.Time': 'time',
                  'Decimal': 'number', 'Int': 'integer', 'Double': 'float', 'Bool': 'boolean', 'Schema.Duration': 'duration', 'Schema.Quantity': 'quantity'}

def type_ident(label):
    return '_' + label if label[0].isdigit() else label

def lower_camel(label):
    if label[0].isdigit(): return '_' + label
    m = re.match(r'^([A-Z]+)(.*)$', label)
    if not m: return label
    up, rest = m.groups()
    if len(up) > 1 and rest and rest[0].islower():
        s = up[:-1].lower() + up[-1] + rest
    else:
        s = up.lower() + rest
    return s

def esc(name):
    return f'`{name}`' if name in SWIFT_KEYWORDS else name

# ---------------------------------------------------------------- model

class Model:
    def __init__(self, v, only=None, full=None):
        self.v = v
        self.full = full
        self.entry_class = {}
        # classes we generate: everything except data types and the Quantity tree
        skip = set(DATATYPES)
        cls = [c for c in v.classes if c not in skip]
        self.enum_classes = set(c for c in cls if v.is_a(c, 'Enumeration'))
        if only:
            cls = self.closure(only, cls)
            # also include enumerations used by included classes (closed sets, cheap)
            extra = set()
            for c in cls:
                for a in v.ancestors(c):
                    for p, ds in v.prop_domains.items():
                        if a in ds:
                            extra.update(r for r in v.prop_ranges[p] if r in self.enum_classes)
            cls = sorted(set(cls) | set(self.closure(sorted(extra), [c for c in v.classes if c not in skip])))
        self.classes = sorted(cls)
        self.cset = set(self.classes)
        # Properties per class (flattened over ancestors)
        self.own_props = collections.defaultdict(list)
        for p, ds in v.prop_domains.items():
            for d in ds: self.own_props[d].append(p)
        self.flat = {}
        for c in self.classes:
            seen = []
            for a in reversed(v.ancestors(c)):
                for p in sorted(self.own_props.get(a, [])):
                    if p not in seen: seen.append(p)
            self.flat[c] = seen
        used = set()
        for c in self.classes:
            if c not in self.enum_classes: used.update(self.flat[c])
        self.props = sorted(used)
        # value types per property
        self.value_types = {}
        self.unions = {}  # union name -> list of (case, swift type, kind)
        for p in self.props:
            self.value_types[p] = self.value_type(p) if full is None else self.subset_value_type(p)
        if full is not None:
            dropped = {p for p, t in self.value_types.items() if t is None}
            self.dropped_props = len(dropped)
            self.props = [p for p in self.props if p not in dropped]
            for c in self.flat: self.flat[c] = [p for p in self.flat[c] if p not in dropped]
            self.value_types = {p: t for p, t in self.value_types.items() if t is not None}

    def subset_value_type(self, p):
        """Same API shape as the full module, minus cases for classes that are not generated."""
        f = self.full
        case, st, kind = f.value_types[p]
        keep = lambda st: st not in f.entry_class or f.entry_class[st] in self.cset
        if case is not None:
            return (case, st, kind) if keep(st) else None
        entries = [e for e in f.unions[st] if keep(e[1])]
        if not entries: return None
        self.unions[st] = entries
        return (None, st, 'value')

    def closure(self, roots, cls):
        v = self.v
        allowed = set(cls)
        want = set()
        stack = [r for r in roots]
        while stack:
            c = stack.pop()
            if c in want or c not in allowed: continue
            want.add(c)
            stack.extend(a for a in v.ancestors(c) if a in allowed)
        return sorted(want)

    def proto(self, c):
        name = type_ident(c) + 'Protocol'
        return '_' + name if c in self.v.superseded else name

    def concrete(self, c):
        return '_' + type_ident(c) if c in self.v.superseded else type_ident(c)

    def range_entry(self, r):
        """-> (case name, swift storage type, kind) or None"""
        v = self.v
        if r in DATATYPES:
            st = DATATYPES[r]
            return (CASE_FOR_SWIFT[st], st, 'value')
        if r not in self.cset: return None
        if r in self.enum_classes and not [ch for ch in v.children.get(r, []) if ch in self.cset]:
            e = (lower_camel(r), self.concrete(r), 'value')
        else:
            e = (lower_camel(r), f'any {self.proto(r)}', 'node')
        self.entry_class[e[1]] = r
        return e

    def value_type(self, p):
        entries = []
        for r in self.v.prop_ranges[p]:
            e = self.range_entry(r)
            if e and e[1] not in [x[1] for x in entries]: entries.append(e)
        if not entries: entries = [('text', 'String', 'value')]
        if len(entries) == 1:
            return entries[0]
        entries.sort(key=lambda e: e[0])
        name = 'Or'.join(type_ident(e[0][0].upper() + e[0][1:]) for e in entries)
        self.unions[name] = entries
        return (None, name, 'value')

    def domain_of(self, c):
        v = self.v
        if self.v.part.get(c) == 'https://health-lifesci.schema.org' or v.is_a(c, 'MedicalEntity'): return 'Health'
        if c in self.enum_classes: return 'Core'
        if v.is_a(c, 'CreativeWork'): return 'CreativeWorks'
        if v.is_a(c, 'Event'): return 'Events'
        if v.is_a(c, 'Action'): return 'Actions'
        if any(v.is_a(c, r) for r in ('Place', 'Organization', 'Person')): return 'PlacesOrganizations'
        if any(v.is_a(c, r) for r in ('Product', 'Offer', 'Demand', 'PriceSpecification', 'Order', 'Invoice', 'Service',
                                         'MerchantReturnPolicy', 'OfferShippingDetails', 'ShippingDeliveryTime', 'ShippingRateSettings',
                                         'ShippingService', 'ShippingConditions', 'DeliveryTimeSettings', 'MemberProgram', 'MemberProgramTier',
                                         'OrderItem', 'ParcelDelivery', 'Brand', 'ProductReturnPolicy', 'TypeAndQuantityNode',
                                         'UnitPriceSpecification', 'BusinessEntityType', 'BusinessFunction', 'WarrantyPromise',
                                         'MerchantReturnPolicySeasonalOverride', 'Ticket', 'Reservation', 'Trip', 'FinancialIncentive')): return 'Commerce'
        return 'Intangibles'

# ---------------------------------------------------------------- emitters

RUNTIME_B = r'''
import Foundation

/// A value that can be written as JSON-LD.
public protocol JSONLDValue {
    func writeValue(to w: inout JSONLDWriter)
}

/// A schema.org node (an object with an @type).
public protocol JSONLDNode: JSONLDValue {
    static var schemaType: String { get }
    var id: Schema.URL? { get }
    func writeProperties(to w: inout JSONLDWriter)
}

extension JSONLDNode {
    public func writeValue(to w: inout JSONLDWriter) {
        w.beginObject()
        w.raw("\"@type\":")
        w.string(Self.schemaType)
        if let id { w.raw(",\"@id\":"); w.string(id.value) }
        writeProperties(to: &w)
        w.endObject()
    }

    /// Encodes the node as a top-level JSON-LD document.
    public func jsonLD() -> String {
        var w = JSONLDWriter()
        w.beginObject()
        w.raw("\"@context\":\"https://schema.org\",\"@type\":")
        w.string(Self.schemaType)
        if let id { w.raw(",\"@id\":"); w.string(id.value) }
        writeProperties(to: &w)
        w.endObject()
        return w.output
    }
}

/// Minimal streaming JSON writer.
public struct JSONLDWriter {
    public private(set) var output = ""
    @usableFromInline var needsComma: [Bool] = []
    public init() {}

    public mutating func beginObject() { output += "{"; needsComma.append(true) }
    public mutating func endObject() { output += "}"; needsComma.removeLast() }
    public mutating func raw(_ s: String) { output += s }

    mutating func key(_ k: String) {
        output += ","
        string(k)
        output += ":"
    }

    public mutating func value<V: JSONLDValue>(_ k: String, _ v: V?) {
        guard let v else { return }
        key(k); v.writeValue(to: &self)
    }

    public mutating func node(_ k: String, _ v: (any JSONLDNode)?) {
        guard let v else { return }
        key(k); v.writeValue(to: &self)
    }

    public mutating func string(_ s: String) {
        output += "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case "<": output += "\\u003c"   // keeps </script> out of inline JSON-LD
            case _ where u.value < 0x20: output += String(format: "\\u%04x", u.value)
            default: output.unicodeScalars.append(u)
            }
        }
        output += "\""
    }
}

extension String: JSONLDValue { public func writeValue(to w: inout JSONLDWriter) { w.string(self) } }
extension Bool: JSONLDValue { public func writeValue(to w: inout JSONLDWriter) { w.raw(self ? "true" : "false") } }
extension Int: JSONLDValue { public func writeValue(to w: inout JSONLDWriter) { w.raw(String(self)) } }
extension Double: JSONLDValue { public func writeValue(to w: inout JSONLDWriter) { w.raw(isFinite ? String(self) : "null") } }
extension Decimal: JSONLDValue { public func writeValue(to w: inout JSONLDWriter) { w.raw(description) } }
'''

SCHEMA_NS = r'''
/// schema.org data types.
public enum Schema {
    public struct URL: Hashable, Sendable, ExpressibleByStringLiteral, JSONLDValue__CODABLE__ {
        public var value: String
        public init(_ value: String) { self.value = value }
        public init(stringLiteral value: String) { self.value = value }
        public func writeValue(to w: inout JSONLDWriter) { w.string(value) }
    }
    /// ISO 8601 calendar date, e.g. 2026-10-17.
    public struct Date: Hashable, Sendable, ExpressibleByStringLiteral, JSONLDValue__CODABLE__ {
        public var value: String
        public init(year: Int, month: Int, day: Int) {
            value = String(format: "%04d-%02d-%02d", year, month, day)
        }
        public init(stringLiteral value: String) { self.value = value }
        public func writeValue(to w: inout JSONLDWriter) { w.string(value) }
    }
    /// ISO 8601 date and time, e.g. 2026-10-17T19:30:00+01:00.
    public struct DateTime: Hashable, Sendable, ExpressibleByStringLiteral, JSONLDValue__CODABLE__ {
        public var value: String
        public init(_ date: Foundation.Date) { value = ISO8601DateFormatter().string(from: date) }
        public init(stringLiteral value: String) { self.value = value }
        public func writeValue(to w: inout JSONLDWriter) { w.string(value) }
    }
    /// ISO 8601 time of day, e.g. 19:30:00.
    public struct Time: Hashable, Sendable, ExpressibleByStringLiteral, JSONLDValue__CODABLE__ {
        public var value: String
        public init(stringLiteral value: String) { self.value = value }
        public func writeValue(to w: inout JSONLDWriter) { w.string(value) }
    }
    /// ISO 8601 duration, e.g. PT1H30M.
    public struct Duration: Hashable, Sendable, ExpressibleByStringLiteral, JSONLDValue__CODABLE__ {
        public var value: String
        public init(stringLiteral value: String) { self.value = value }
        public func writeValue(to w: inout JSONLDWriter) { w.string(value) }
    }
    /// A quantity such as "3 kg" (schema.org Quantity, Distance, Energy, Mass).
    public struct Quantity: Hashable, Sendable, ExpressibleByStringLiteral, JSONLDValue__CODABLE__ {
        public var value: String
        public init(stringLiteral value: String) { self.value = value }
        public func writeValue(to w: inout JSONLDWriter) { w.string(value) }
    }
}
'''

SCHEMA_CODABLE_EXT = r'''
extension Schema.URL { public init(from d: Decoder) throws { value = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(value) } }
extension Schema.Date { public init(from d: Decoder) throws { value = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(value) } }
extension Schema.DateTime { public init(from d: Decoder) throws { value = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(value) } }
extension Schema.Time { public init(from d: Decoder) throws { value = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(value) } }
extension Schema.Duration { public init(from d: Decoder) throws { value = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(value) } }
extension Schema.Quantity { public init(from d: Decoder) throws { value = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(value) } }
'''

# Variant a runtime: Codable. JSONLDWriter kept only for enum/datatype writeValue
# conformance compatibility; encoding goes through JSONEncoder.
RUNTIME_A = r'''
import Foundation

public protocol JSONLDValue {}
public protocol JSONLDNode: JSONLDValue, Codable {
    static var schemaType: String { get }
}
extension JSONLDNode {
    /// Encodes the node as a top-level JSON-LD document via JSONEncoder.
    public func jsonLD() throws -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.withoutEscapingSlashes]
        let body = try enc.encode(self)
        var s = String(decoding: body, as: UTF8.self)
        s.removeFirst()
        return "{\"@context\":\"https://schema.org\"," + s
    }
}

/// Holds an existential node so synthesized Codable works on polymorphic properties.
@propertyWrapper
public struct Polymorphic<Value>: Codable {
    public var wrappedValue: Value?
    public init(wrappedValue: Value?) { self.wrappedValue = wrappedValue }
    public init() { wrappedValue = nil }
    public func encode(to encoder: Encoder) throws {
        if let v = wrappedValue { try (v as! any Encodable).encode(to: encoder) }
        else { var c = encoder.singleValueContainer(); try c.encodeNil() }
    }
    public init(from decoder: Decoder) throws {
        wrappedValue = try decodeNode(from: decoder) as? Value
    }
}

struct TypeKey: CodingKey {
    var stringValue: String; var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Decodes any schema.org node by reading its @type.
public func decodeNode(from decoder: Decoder) throws -> any JSONLDNode {
    let c = try decoder.container(keyedBy: TypeKey.self)
    let t = try c.decode(String.self, forKey: TypeKey(stringValue: "@type"))
    guard let type = nodeType(named: t) else {
        throw DecodingError.dataCorruptedError(forKey: TypeKey(stringValue: "@type"), in: c, debugDescription: "unknown @type \(t)")
    }
    return try type.init(from: decoder)
}

extension KeyedEncodingContainer {
    public mutating func encode<V>(_ value: Polymorphic<V>, forKey key: Key) throws {
        if value.wrappedValue != nil { try encodeIfPresent(value, forKey: key) }
    }
}
extension KeyedDecodingContainer {
    public func decode<V>(_ type: Polymorphic<V>.Type, forKey key: Key) throws -> Polymorphic<V> {
        try decodeIfPresent(type, forKey: key) ?? Polymorphic()
    }
}
'''

RUNTIME_D_EXTRA = r'''
/// Insertion-ordered property storage.
public struct JSONLDStorage {
    @usableFromInline var keys: [String] = []
    @usableFromInline var values: [String: Any] = [:]
    public init() {}

    public subscript<V>(key: String) -> V? {
        get { values[key] as? V }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    public func write(to w: inout JSONLDWriter) {
        for k in keys where k != "@id" {
            if let v = values[k] as? any JSONLDValue {
                w.value(k, v)
            }
        }
    }
}

extension JSONLDWriter {
    public mutating func value(_ k: String, _ v: any JSONLDValue) {
        key(k); v.writeValue(to: &self)
    }
}

/// A node whose properties live in `storage`.
public protocol JSONLDStorageNode: JSONLDNode {
    var storage: JSONLDStorage { get set }
}
extension JSONLDStorageNode {
    public var id: Schema.URL? {
        get { storage["@id"] }
        set { storage["@id"] = newValue }
    }
    public func writeProperties(to w: inout JSONLDWriter) {
        storage.write(to: &w)
    }
}
'''


class Emitter:
    def __init__(self, model, variant, out):
        self.m, self.var, self.out = model, variant, out
        self.v = model.v
        self.codable = variant == 'a'
        self.dict = variant in ('d', 'e')
        self.split = variant == 'c'
        self.files = collections.defaultdict(dict)  # module -> {filename: text}
        self.total_bytes = 0

    def mod(self, domain):
        if not self.split: return 'SchemaOrg'
        return 'SchemaOrg' + domain

    def pub(self):
        return 'public '

    def deprecation(self, term, kind):
        if term not in self.v.superseded: return ''
        new = self.v.superseded[term]
        if new is None:
            return '@available(*, deprecated, message: "superseded in schema.org")\n'
        if kind == 'type':
            nn = type_ident(new)
        elif kind == 'proto':
            nn = type_ident(new) + 'Protocol'
        else:
            nn = lower_camel(new) if kind == 'case' else new
        return f'@available(*, deprecated, renamed: "{nn}")\n'

    # -- protocols
    def emit_protocol(self, c):
        m, v = self.m, self.v
        parents = [m.proto(p) for p in v.parents.get(c, []) if p in m.cset]
        if self.var == 'e':
            parents += ['Has' + type_ident(p[0].upper() + p[1:]) for p in sorted(m.own_props.get(c, [])) if p in m.value_types]
        if not parents:
            parents = ['JSONLDStorageNode' if self.dict else 'JSONLDNode']
        s = f'public protocol {m.proto(c)}: {", ".join(parents)} {{}}\n'
        if c in v.superseded:
            s += self.deprecation(c, 'proto') + f'public typealias {type_ident(c)}Protocol = {m.proto(c)}\n'
        return s

    # -- property storage type
    def stype(self, p):
        case, st, kind = self.m.value_types[p]
        return st, kind

    def emit_struct(self, c):
        m, v = self.m, self.v
        name = m.concrete(c)
        props = m.flat[c]
        conf = m.proto(c) + (', Codable' if self.codable else '')
        L = []
        L.append(f'public struct {name}: {conf} {{')
        L.append(f'    public static let schemaType = "{c}"')
        if self.codable:
            L.append(f'    public var atType = "{c}"')
            L.append('    public var id: Schema.URL?')
        elif self.dict:
            L.append('    public var storage = JSONLDStorage()')
        else:
            L.append('    public var id: Schema.URL?')
        deprecated_accessors = []
        if self.var != 'e':
            for p in props:
                st, kind = self.stype(p)
                pn = esc(p)
                dep = p in v.superseded
                if self.dict:
                    acc = f'{{ get {{ storage["{p}"] }} set {{ storage["{p}"] = newValue }} }}'
                    if dep:
                        L.append('    ' + self.deprecation(p, 'prop').strip())
                    L.append(f'    public var {pn}: ({st})? {acc}')
                    continue
                stored = '_' + p if dep else pn
                wrapper = '@Polymorphic ' if (self.codable and kind == 'node') else ''
                vis = 'var' if dep else 'public var'
                L.append(f'    {wrapper}{vis} {stored}: ({st})?')
                if dep:
                    deprecated_accessors.append(
                        '    ' + self.deprecation(p, 'prop').strip() + '\n'
                        f'    public var {pn}: ({st})? {{ get {{ {stored} }} set {{ {stored} = newValue }} }}')
        L.extend(deprecated_accessors)
        L.append('    public init() {}')
        if self.codable:
            keys = ['        case atType = "@type"', '        case id = "@id"']
            for p in props:
                if p in v.superseded: keys.append(f'        case _{p} = "{p}"')
                else: keys.append(f'        case {esc(p)}')
            L.append('    enum CodingKeys: String, CodingKey {')
            L.extend(keys)
            L.append('    }')
        elif not self.dict:
            L.append('    public func writeProperties(to w: inout JSONLDWriter) {')
            for p in props:
                st, kind = self.stype(p)
                stored = '_' + p if p in v.superseded else esc(p)
                fn = 'node' if kind == 'node' else 'value'
                L.append(f'        w.{fn}("{p}", {stored})')
            L.append('    }')
        L.append('}')
        s = '\n'.join(L) + '\n'
        if c in v.superseded:
            s += self.deprecation(c, 'type') + f'public typealias {type_ident(c)} = {name}\n'
        return s

    def emit_enum(self, c):
        m, v = self.m, self.v
        name = m.concrete(c)
        seen = set()
        if not v.members.get(c):
            # no members in the vocabulary: open set of IRIs
            L = [f'public struct {name}: {m.proto(c)}, RawRepresentable, Hashable, Sendable{", Codable" if self.codable else ""} {{',
                 '    public var rawValue: String',
                 '    public init(rawValue: String) { self.rawValue = rawValue }']
        else:
            L = [f'public enum {name}: String, Sendable, {m.proto(c)} {{']
        for mem in sorted(v.members.get(c, [])):
            cn = esc(lower_camel(mem))
            if cn in seen: continue
            seen.add(cn)
            dep = self.deprecation(mem, 'case')
            if dep: L.append('    ' + dep.strip())
            L.append(f'    case {cn} = "{mem}"')
        L.append(f'    public static let schemaType = "{c}"')
        if not self.codable:
            L.append('    public func writeValue(to w: inout JSONLDWriter) { w.string("https://schema.org/" + rawValue) }')
        if self.codable:
            pass  # RawRepresentable String enums get synthesized Codable
        elif self.dict:
            L.append('    public var storage: JSONLDStorage { get { JSONLDStorage() } set {} }')
        else:
            L.append('    public var id: Schema.URL? { nil }')
            L.append('    public func writeProperties(to w: inout JSONLDWriter) {}')
        L.append('}')
        s = '\n'.join(L) + '\n'
        if self.codable and v.members.get(c):
            s += (f'extension {name} {{ public func encode(to e: Encoder) throws {{ var c = e.singleValueContainer(); '
                  f'try c.encode("https://schema.org/" + rawValue) }}\n'
                  f'    public init(from d: Decoder) throws {{ let s = try d.singleValueContainer().decode(String.self)\n'
                  f'        guard let v = Self(rawValue: s.replacingOccurrences(of: "https://schema.org/", with: "")) else {{\n'
                  f'            throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: s)) }}\n'
                  f'        self = v }} }}\n')
        if c in v.superseded:
            s += self.deprecation(c, 'type') + f'public typealias {type_ident(c)} = {name}\n'
        return s

    def emit_union(self, name, entries):
        L = []
        lits = []
        kinds = [e[1] for e in entries]
        strcase = None
        for cand in ('String', 'Schema.URL', 'DATE', 'Schema.Date', 'Schema.DateTime', 'Schema.Time', 'Schema.Duration', 'Schema.Quantity'):
            if cand == 'DATE':
                if 'Schema.Date' in kinds and 'Schema.DateTime' in kinds: strcase = 'DATE'; break
                continue
            if cand in kinds: strcase = cand; break
        if strcase: lits.append('ExpressibleByStringLiteral')
        intcase = 'integer' if 'Int' in kinds else ('number' if 'Decimal' in kinds else None)
        if intcase: lits.append('ExpressibleByIntegerLiteral')
        conf = ['JSONLDValue'] + lits + (['Codable'] if self.codable else [])
        L.append(f'public enum {name}: {", ".join(conf)} {{')
        for case, st, kind in entries:
            L.append(f'    case {esc(case)}({st})')
        if strcase == 'DATE':
            L.append('    public init(stringLiteral v: String) { self = v.contains("T") ? .dateTime(.init(stringLiteral: v)) : .date(.init(stringLiteral: v)) }')
        elif strcase == 'String':
            L.append('    public init(stringLiteral v: String) { self = .text(v) }')
        elif strcase:
            L.append(f'    public init(stringLiteral v: String) {{ self = .{CASE_FOR_SWIFT[strcase]}(.init(stringLiteral: v)) }}')
        if intcase == 'integer':
            L.append('    public init(integerLiteral v: Int) { self = .integer(v) }')
        elif intcase:
            L.append('    public init(integerLiteral v: Int) { self = .number(Decimal(v)) }')
        if not self.codable:
            L.append('    public func writeValue(to w: inout JSONLDWriter) {')
            L.append('        switch self {')
            for case, st, kind in entries:
                L.append(f'        case .{esc(case)}(let v): v.writeValue(to: &w)')
            L.append('        }')
            L.append('    }')
        if self.codable:
            L.append('    public func encode(to e: Encoder) throws {')
            L.append('        switch self {')
            for case, st, kind in entries:
                if kind == 'node':
                    L.append(f'        case .{esc(case)}(let v): try v.encode(to: e)')
                else:
                    L.append(f'        case .{esc(case)}(let v): var c = e.singleValueContainer(); try c.encode(v)')
            L.append('        }')
            L.append('    }')
            L.append('    public init(from d: Decoder) throws {')
            for case, st, kind in entries:
                if kind == 'node':
                    proto = st[4:]
                    L.append(f'        if let n = try? decodeNode(from: d) as? {proto} {{ self = .{esc(case)}(n); return }}')
                else:
                    L.append(f'        if let v = try? d.singleValueContainer().decode({st}.self) {{ self = .{esc(case)}(v); return }}')
            L.append(f'        throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "no case of {name} matched"))')
            L.append('    }')
        L.append('}')
        return '\n'.join(L) + '\n'

    def emit_mixins(self):
        """variant e: one protocol + extension per property."""
        out = []
        for p in self.m.props:
            st, kind = self.stype(p)
            pn = 'Has' + type_ident(p[0].upper() + p[1:])
            out.append(f'public protocol {pn}: JSONLDStorageNode {{}}\n'
                       f'extension {pn} {{\n'
                       + ('    ' + self.deprecation(p, 'prop').strip() + '\n' if p in self.v.superseded else '') +
                       f'    public var {esc(p)}: ({st})? {{ get {{ storage["{p}"] }} set {{ storage["{p}"] = newValue }} }}\n}}\n')
        return out

    def chunk(self, module, prefix, items, n):
        for i in range(0, len(items), n):
            self.add(module, f'{prefix}{i // n:03d}.swift', '\n'.join(items[i:i + n]))

    def add(self, module, fname, body):
        header = '// Generated from schema.org. Do not edit.\n'
        if module != self.core():
            header += f'import Foundation\nimport {self.core()}\n'
        else:
            header += 'import Foundation\n'
        text = header + body
        self.files[module][fname] = text
        self.total_bytes += len(text.encode())

    def core(self):
        return 'SchemaOrgCore' if self.split else 'SchemaOrg'

    def generate(self):
        m = self.m
        core = self.core()
        runtime = RUNTIME_A if self.codable else RUNTIME_B
        if self.dict: runtime += RUNTIME_D_EXTRA
        schema = SCHEMA_NS.replace('__CODABLE__', ', Codable' if self.codable else '')
        if self.codable:
            schema = re.sub(r'\n *public func writeValue\(to w: inout JSONLDWriter\) \{[^\n]*\}', '', schema)
        if self.codable: schema += SCHEMA_CODABLE_EXT
        self.files[core]['Runtime.swift'] = '// Generated. Do not edit.\n' + runtime
        self.files[core]['Schema.swift'] = '// Generated. Do not edit.\nimport Foundation\n' + schema
        for f in ('Runtime.swift', 'Schema.swift'): self.total_bytes += len(self.files[core][f].encode())
        protos = [self.emit_protocol(c) for c in m.classes]
        self.chunk(core, 'Protocols', protos, 60)
        unions = [self.emit_union(n, e) for n, e in sorted(m.unions.items())]
        self.chunk(core, 'Values', unions, 25)
        if self.var == 'e':
            self.chunk(core, 'Properties', self.emit_mixins(), 60)
        enums = [self.emit_enum(c) for c in m.classes if c in m.enum_classes]
        self.chunk(core, 'Enumerations', enums, 15)
        for c in m.classes:
            if c in m.enum_classes: continue
            dom = m.domain_of(c) if self.split else None
            mod = self.mod(dom) if self.split else core
            self.add(mod, f'{m.concrete(c)}.swift', self.emit_struct(c))
        if self.codable:
            L = ['/// Maps an @type to its Swift type for decoding.',
                 'public func nodeType(named name: String) -> (any JSONLDNode.Type)? {', '    switch name {']
            for c in m.classes:
                if c in m.enum_classes: continue
                L.append(f'    case "{c}": return {m.concrete(c)}.self')
            L += ['    default: return nil', '    }', '}']
            self.add(core, 'Registry.swift', '\n'.join(L) + '\n')

    def write(self, app_sources):
        if os.path.exists(self.out): shutil.rmtree(self.out)
        for mod, files in self.files.items():
            d = os.path.join(self.out, 'Sources', mod)
            os.makedirs(d)
            for f, t in files.items():
                open(os.path.join(d, f), 'w').write(t)
        mods = sorted(self.files)
        if self.split:
            # umbrella module
            d = os.path.join(self.out, 'Sources', 'SchemaOrg')
            os.makedirs(d)
            open(os.path.join(d, 'Exports.swift'), 'w').write(''.join(f'@_exported import {x}\n' for x in mods))
        d = os.path.join(self.out, 'Sources', 'App')
        os.makedirs(d)
        for f, t in app_sources.items():
            open(os.path.join(d, f), 'w').write(t)
        targets = []
        for x in mods:
            deps = [] if x == self.core() else [self.core()]
            targets.append(f'        .target(name: "{x}", dependencies: {json.dumps(deps)}),')
        if self.split:
            targets.append(f'        .target(name: "SchemaOrg", dependencies: {json.dumps(mods)}),')
        targets.append('        .executableTarget(name: "App", dependencies: ["SchemaOrg"]),')
        pkg = ('// swift-tools-version: 6.0\nimport PackageDescription\n\n'
               f'let package = Package(\n    name: "SchemaSpike{self.var.upper()}",\n    platforms: [.macOS(.v14)],\n'
               '    targets: [\n' + '\n'.join(targets) + '\n    ],\n    swiftLanguageModes: [.v5]\n)\n')
        open(os.path.join(self.out, 'Package.swift'), 'w').write(pkg)


def main():
    args = sys.argv[1:]
    vocab, out = args[0], args[1]
    variants = 'abcde'
    only = None
    if '--variants' in args: variants = args[args.index('--variants') + 1].split(',')
    if '--only' in args: only = args[args.index('--only') + 1].split(',')
    v = Vocab(vocab)
    m = Model(v, only, full=Model(v) if only else None)
    here = os.path.dirname(os.path.abspath(__file__))
    stats = {
        'release_nodes': v.release_nodes, 'skipped_pending': v.skipped_pending, 'skipped_external': v.skipped_external,
        'classes_generated': len(m.classes), 'structs': len([c for c in m.classes if c not in m.enum_classes]),
        'enumeration_types': len([c for c in m.classes if c in m.enum_classes]),
        'enumeration_members': sum(len(set(v.members.get(c, []))) for c in m.classes if c in m.enum_classes),
        'properties': len(m.props), 'union_enums': len(m.unions),
        'flattened_stored_properties': sum(len(m.flat[c]) for c in m.classes if c not in m.enum_classes),
        'superseded_terms': len(v.superseded),
        'superseded_generated': len([t for t in v.superseded if t in m.cset or t in m.props or any(t in v.members.get(c, []) for c in m.enum_classes & m.cset)]),
        'dropped_props_subset': getattr(m, 'dropped_props', 0),
        'max_props_per_struct': max(len(m.flat[c]) for c in m.classes if c not in m.enum_classes),
        'data_types': sorted(set(DATATYPES)),
    }
    stats['variants'] = {}
    for var in variants:
        e = Emitter(m, var, os.path.join(out, var))
        e.generate()
        app_dir = os.path.join(here, 'app')
        app = {f: open(os.path.join(app_dir, f)).read() for f in os.listdir(app_dir) if f.endswith('.swift') and not f.startswith('render_')}
        app['Render.swift'] = open(os.path.join(app_dir, 'render_codable.swift' if var == 'a' else 'render_plain.swift')).read()
        e.write(app)
        stats['variants'][var] = {'bytes': e.total_bytes, 'files': sum(len(f) for f in e.files.values()),
                                  'modules': {k: len(f) for k, f in e.files.items()}}
        if var == 'c':
            dom = collections.Counter(m.domain_of(c) for c in m.classes if c not in m.enum_classes)
            stats['domains'] = dict(dom)
    json.dump(stats, open(os.path.join(out, 'stats.json'), 'w'), indent=1)
    print(json.dumps(stats, indent=1))

if __name__ == '__main__':
    main()
