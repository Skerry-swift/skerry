import Foundation

/// A route table written once, as a manifest the build plugin turns into a `Routable` enum
/// with `location`, `init?(location:)` and `rendering`.
///
///     enum Route
///     locales   en fr de                         # optional; the first is the default
///     # case    shape                            options
///     home      /
///     post      /:locale?/posts/:slug
///     archive   /archive/:year:Int
///     search    /search?q=:query&page=:page:Int=1   on-demand
///
/// - Path slots are `:name` (`String`) or `:name:Int`.
/// - Query items are `key=:name` (`String?`), `key=:name:Int` (`Int?`), or with a default,
///   `key=:name=text` (`String = "text"`) and `key=:name:Int=1` (`Int = 1`). A value equal to
///   its default is left out of the URL, and a missing or malformed value reads as the default.
/// - `/:locale?` as the first segment adds `locale: SiteLocale = <default>`: the default
///   locale has no prefix, the others are `/fr/…`. It needs a `locales` line.
///
/// Cases are tried in order; the first match wins.
public struct RouteManifest: Equatable, Sendable {
    public enum ParamType: String, Sendable {
        case string = "String"
        case int = "Int"
    }

    public enum Segment: Equatable, Sendable {
        case literal(String)
        case slot(name: String, type: ParamType)
    }

    public struct QueryItem: Equatable, Sendable {
        public let key: String
        public let name: String
        public let type: ParamType
        /// The default as written in the manifest; nil makes the parameter optional.
        public let defaultValue: String?

        public init(key: String, name: String, type: ParamType, defaultValue: String? = nil) {
            self.key = key
            self.name = name
            self.type = type
            self.defaultValue = defaultValue
        }
    }

    public struct Case: Equatable, Sendable {
        public let name: String
        public let segments: [Segment]
        public let query: [QueryItem]
        public let onDemand: Bool
        public let line: Int
        /// The shape starts with `/:locale?`.
        public var localized = false
    }

    public var enumName = "Route"
    public var cases: [Case] = []
    /// Locale codes from the `locales` line; the first is the default.
    public var locales: [String] = []

    public struct ParseError: Error, CustomStringConvertible {
        public let messages: [String]
        public var description: String { messages.joined(separator: "\n") }
    }

    /// Parses a manifest. `file` is used in error messages, which follow the
    /// `file:line: error:` form so Xcode and SwiftPM show them at the manifest line.
    public static func parse(_ text: String, file: String = "routes.manifest") throws -> RouteManifest {
        var manifest = RouteManifest()
        var errors: [String] = []
        func fail(_ line: Int, _ message: String) { errors.append("\(file):\(line): error: \(message)") }
        var localeLine: Int?

        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let lineNumber = index + 1
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            if line.isEmpty { continue }
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            if words[0] == "enum" {
                guard words.count == 2, isIdentifier(words[1]) else { fail(lineNumber, "expected `enum Name`"); continue }
                manifest.enumName = words[1]
                continue
            }
            if words[0] == "locales" {
                let codes = Array(words.dropFirst())
                if codes.isEmpty { fail(lineNumber, "expected `locales en fr …`") }
                for code in codes where !isLocaleCode(code) {
                    fail(lineNumber, "bad locale \(code); use a code such as en, fr or pt-BR")
                }
                if Set(codes).count != codes.count { fail(lineNumber, "a locale is listed twice") }
                if localeLine != nil { fail(lineNumber, "locales are declared twice") }
                manifest.locales = codes
                localeLine = lineNumber
                continue
            }
            guard words.count >= 2, isIdentifier(words[0]) else {
                fail(lineNumber, "expected `caseName /shape [on-demand]`")
                continue
            }
            let options = Set(words.dropFirst(2))
            if let unknown = options.subtracting(["on-demand", "prerender"]).first {
                fail(lineNumber, "unknown option \(unknown); use on-demand or prerender")
            }
            var shape = words[1]
            guard shape.hasPrefix("/") else { fail(lineNumber, "shape must start with /"); continue }
            var localized = false
            var names: Set<String> = []
            if shape == "/:locale?" || shape.hasPrefix("/:locale?/") || shape.hasPrefix("/:locale??") {
                localized = true
                names.insert("locale")
                shape = String(shape.dropFirst("/:locale?".count))
                if !shape.hasPrefix("/") { shape = "/" + shape }
            } else if shape.contains(":locale?") {
                fail(lineNumber, ":locale? must be the first segment")
                continue
            }
            let parts = shape.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            var segments: [Segment] = []
            for piece in parts[0].split(separator: "/") {
                let piece = String(piece)
                if piece.hasPrefix(":") {
                    guard let (name, type) = parseSlot(String(piece.dropFirst())) else {
                        fail(lineNumber, "bad slot \(piece); use :name or :name:Int")
                        continue
                    }
                    if !names.insert(name).inserted { fail(lineNumber, "\(name) is used twice") }
                    segments.append(.slot(name: name, type: type))
                } else {
                    segments.append(.literal(piece))
                }
            }
            var query: [QueryItem] = []
            if parts.count == 2 {
                for item in parts[1].split(separator: "&") {
                    let kv = item.split(separator: "=", maxSplits: 1).map(String.init)
                    guard kv.count == 2, kv[1].hasPrefix(":") else {
                        fail(lineNumber, "bad query item \(item); use key=:name, key=:name:Int or key=:name:Int=1")
                        continue
                    }
                    let spec = kv[1].dropFirst().split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    guard let (name, type) = parseSlot(spec[0]) else {
                        fail(lineNumber, "bad query item \(item); use key=:name, key=:name:Int or key=:name:Int=1")
                        continue
                    }
                    let defaultValue = spec.count == 2 ? spec[1] : nil
                    if let defaultValue, type == .int, Int(defaultValue) == nil {
                        fail(lineNumber, "default for \(name) must be an integer, got \(defaultValue)")
                    }
                    if !names.insert(name).inserted { fail(lineNumber, "\(name) is used twice") }
                    query.append(QueryItem(key: kv[0], name: name, type: type, defaultValue: defaultValue))
                }
            }
            if localized && manifest.locales.isEmpty && localeLine == nil {
                fail(lineNumber, ":locale? needs a `locales` line before the first route that uses it")
            }
            if manifest.cases.contains(where: { $0.name == words[0] }) {
                fail(lineNumber, "case \(words[0]) is declared twice")
            }
            var new = Case(name: words[0], segments: segments, query: query, onDemand: options.contains("on-demand"), line: lineNumber)
            new.localized = localized
            if let earlier = manifest.cases.first(where: { $0.shadows(new) }) {
                fail(lineNumber, "\(new.name) can never match: \(earlier.name) on line \(earlier.line) matches the same URLs first")
            }
            manifest.cases.append(new)
        }
        if manifest.cases.isEmpty { errors.append("\(file): error: the route table has no cases") }
        if !errors.isEmpty { throw ParseError(messages: errors) }
        return manifest
    }

    private static func parseSlot(_ text: String) -> (String, ParamType)? {
        let bits = text.split(separator: ":").map(String.init)
        guard let name = bits.first, isIdentifier(name), !name.hasPrefix("_"), name != "locale", bits.count <= 2 else { return nil }
        if bits.count == 1 { return (name, .string) }
        guard let type = ParamType(rawValue: bits[1]) else { return nil }
        return (name, type)
    }

    static func isIdentifier(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, first == "_" || CharacterSet.letters.contains(first) else { return false }
        return s.unicodeScalars.allSatisfy { $0 == "_" || CharacterSet.alphanumerics.contains($0) }
    }

    static func isLocaleCode(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts[0].count >= 2, parts[0].count <= 3,
              parts[0].allSatisfy({ $0.isASCII && $0.isLowercase }) else { return false }
        return parts.count == 1 || parts[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// `en` → `en`, `pt-BR` → `ptBR`.
    static func localeCaseName(_ code: String) -> String {
        code.split(separator: "-").enumerated().map { $0.offset == 0 ? String($0.element) : String($0.element) }.joined()
    }

    // MARK: Code generation

    public func swiftSource(sourceName: String = "routes.manifest", accessLevel: String = "public") -> String {
        let a = accessLevel.isEmpty ? "" : accessLevel + " "
        var out = """
        // Generated by SwiftAstroPlugin from \(sourceName). Do not edit; change the manifest.
        import SwiftAstroShared

        """
        let defaultLocale = locales.first.map { "." + Self.localeCaseName($0) }
        if !locales.isEmpty {
            out += "\n/// Locales from the route table. `\(locales[0])` is the default and has no URL prefix.\n"
            out += "\(a)enum SiteLocale: String, CaseIterable, Sendable {\n"
            for code in locales {
                let name = Self.localeCaseName(code)
                out += name == code ? "    case \(name)\n" : "    case \(name) = \(swiftLiteral(code))\n"
            }
            out += "\n    \(a)static let `default`: SiteLocale = \(defaultLocale!)\n}\n"
        }
        out += "\n\(a)enum \(enumName): Routable {\n"
        for c in cases {
            let params = c.parameters(defaultLocale: defaultLocale).map { p in
                "\(p.name): \(p.swiftType)" + (p.defaultExpression.map { " = \($0)" } ?? "")
            }.joined(separator: ", ")
            out += "    case \(c.name)\(params.isEmpty ? "" : "(\(params))")\n"
        }
        let onDemand = cases.filter(\.onDemand)
        if !onDemand.isEmpty {
            let prerendered = cases.filter { !$0.onDemand }
            out += "\n    \(a)var rendering: Rendering {\n        switch self {\n"
            out += "        case \(onDemand.map { "." + $0.name }.joined(separator: ", ")): .onDemand\n"
            if !prerendered.isEmpty {
                out += "        case \(prerendered.map { "." + $0.name }.joined(separator: ", ")): .prerender\n"
            }
            out += "        }\n    }\n"
        }

        out += "\n    \(a)var location: RouteLocation {\n        switch self {\n"
        for c in cases {
            let bindings = c.parameters(defaultLocale: defaultLocale).map { "let \($0.name)" }.joined(separator: ", ")
            out += "        case .\(c.name)\(bindings.isEmpty ? "" : "(\(bindings))"):\n"
            let segments = c.segments.map { segment -> String in
                switch segment {
                case .literal(let s): return swiftLiteral(s)
                case .slot(let name, .string): return name
                case .slot(let name, .int): return "String(\(name))"
                }
            }
            var path = "[\(segments.joined(separator: ", "))]"
            if c.localized {
                path = "(locale == .default ? [] : [locale.rawValue]) + " + path
            }
            if c.query.isEmpty {
                out += "            return RouteLocation(\(path))\n"
            } else {
                out += "            var _query: [String: String] = [:]\n"
                for item in c.query {
                    let value = item.type == .int ? "String(\(item.name))" : item.name
                    if let defaultValue = item.defaultValue {
                        let literal = item.type == .int ? defaultValue : swiftLiteral(defaultValue)
                        out += "            if \(item.name) != \(literal) { _query[\(swiftLiteral(item.key))] = \(value) }\n"
                    } else {
                        out += "            if let \(item.name) { _query[\(swiftLiteral(item.key))] = \(value) }\n"
                    }
                }
                out += "            return RouteLocation(\(path), query: _query)\n"
            }
        }
        out += "        }\n    }\n"

        out += "\n    \(a)init?(location _location: RouteLocation) {\n        let _segments = _location.segments\n"
        if !locales.isEmpty {
            out += """
                    // A non-default locale prefix, for the cases that allow one.
                    var _localized = _segments
                    var _locale = SiteLocale.default
                    if let _first = _segments.first, let _code = SiteLocale(rawValue: _first), _code != .default {
                        _locale = _code
                        _localized.removeFirst()
                    }

            """
        }
        for c in cases {
            let source = c.localized ? "_localized" : "_segments"
            var conditions = ["\(source).count == \(c.segments.count)"]
            var lets: [String] = []
            for (i, segment) in c.segments.enumerated() {
                switch segment {
                case .literal(let lit): conditions.append("\(source)[\(i)] == \(swiftLiteral(lit))")
                case .slot(let name, .string): lets.append("let \(name) = \(source)[\(i)]")
                case .slot(let name, .int): conditions.append("let \(name) = Int(\(source)[\(i)])")
                }
            }
            for item in c.query {
                let raw = "_location.query[\(swiftLiteral(item.key))]"
                let parsed = item.type == .int ? "\(raw).flatMap { Int($0) }" : raw
                if let defaultValue = item.defaultValue {
                    let literal = item.type == .int ? defaultValue : swiftLiteral(defaultValue)
                    lets.append("let \(item.name) = \(parsed) ?? \(literal)")
                } else {
                    lets.append("let \(item.name) = \(parsed)")
                }
            }
            var args = c.parameters(defaultLocale: defaultLocale).map { "\($0.name): \($0.name)" }
            if c.localized { args[0] = "locale: _locale" }
            out += "        if \(conditions.joined(separator: ", ")) {\n"
            for l in lets { out += "            \(l)\n" }
            out += "            self = .\(c.name)\(args.isEmpty ? "" : "(\(args.joined(separator: ", ")))")\n            return\n        }\n"
        }
        out += "        return nil\n    }\n}\n"
        return out
    }
}

extension RouteManifest.Case {
    struct Parameter {
        let name: String
        let swiftType: String
        let defaultExpression: String?
    }

    func parameters(defaultLocale: String?) -> [Parameter] {
        var result: [Parameter] = []
        if localized { result.append(Parameter(name: "locale", swiftType: "SiteLocale", defaultExpression: defaultLocale)) }
        for case .slot(let name, let type) in segments { result.append(Parameter(name: name, swiftType: type.rawValue, defaultExpression: nil)) }
        for item in query {
            if let defaultValue = item.defaultValue {
                let literal = item.type == .int ? defaultValue : swiftLiteral(defaultValue)
                result.append(Parameter(name: item.name, swiftType: item.type.rawValue, defaultExpression: literal))
            } else {
                result.append(Parameter(name: item.name, swiftType: item.type.rawValue + "?", defaultExpression: nil))
            }
        }
        return result
    }

    /// True when every URL `other` matches is matched by `self` first. A localized case's
    /// default-locale form has the same segments, so it is compared the same way.
    func shadows(_ other: RouteManifest.Case) -> Bool {
        guard segments.count == other.segments.count else { return false }
        if other.localized && !localized { return false }
        for (mine, theirs) in zip(segments, other.segments) {
            switch (mine, theirs) {
            case (.literal(let a), .literal(let b)): if a != b { return false }
            case (.slot(_, .string), _): continue
            case (.slot(_, .int), .slot(_, .int)): continue
            default: return false
            }
        }
        return true
    }
}

func swiftLiteral(_ string: String) -> String {
    "\"" + string.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}
