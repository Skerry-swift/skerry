#if Content
import Foundation
internal import Yams

/// The YAML between the `---` lines at the top of a content file.
enum Frontmatter {
    /// Splits a file into its YAML and its Markdown. `bodyLine` is the file's line number
    /// where the Markdown starts. A file without frontmatter is all Markdown.
    static func split(_ text: String) throws(ContentProblem) -> (yaml: String, body: String, bodyLine: Int) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)[...]
        func isFence(_ line: Substring) -> Bool { line.hasPrefix("---") && line.dropFirst(3).allSatisfy(\.isWhitespace) }
        guard let first = lines.first, isFence(first) else { return ("", text, 1) }
        lines = lines.dropFirst()
        guard let end = lines.firstIndex(where: isFence) else {
            throw ContentProblem(line: 1, "the frontmatter has no closing --- line")
        }
        return (lines[..<end].joined(separator: "\n"), lines[(end + 1)...].joined(separator: "\n"), end + 2)
    }

    /// Decodes the YAML, which starts on line 2 of its file.
    static func decode<T: Decodable>(_ type: T.Type, from yaml: String) throws(ContentProblem) -> T {
        let root: Node
        do {
            root = try compose(yaml: yaml) ?? .mapping(.init([]))
        } catch {
            throw problem(from: error)
        }
        let reader = FrontmatterReader(schema: String(describing: type))
        guard root.mapping != nil else {
            throw ContentProblem(line: 2, "the frontmatter must be a list of `key: value` lines")
        }
        let value: T
        do {
            value = try FrontmatterDecoder(node: root, path: [], reader: reader).value(as: type)
        } catch let problem as ContentProblem {
            throw problem
        } catch {
            throw ContentProblem(line: 2, "\(error)")
        }
        // A misspelled optional key would otherwise do nothing at all.
        if let unread = reader.unreadKeys(in: root).first { throw unread }
        return value
    }

    static func position(_ node: Node) -> (line: Int, column: Int?) {
        (node.mark?.line).map { ($0 + 1, node.mark?.column) } ?? (2, nil)
    }

    private static func problem(from error: any Error) -> ContentProblem {
        switch error as? YamlError {
        case .scanner(_, let problem, let mark, _)?, .parser(_, let problem, let mark, _)?, .composer(_, let problem, let mark, _)?:
            // The usual cause, which YAML's own message does not suggest.
            let hint = problem.contains("mapping values are not allowed") ? "; put quotes around a value that has a colon in it" : ""
            return ContentProblem(line: mark.line + 1, column: mark.column, "the frontmatter is not valid YAML: \(problem)\(hint)")
        case .duplicatedKeysInMapping(let duplicates, let context)?:
            return ContentProblem(line: context.mark.line + 1, "`\(duplicates.joined(separator: "`, `"))` is there more than once")
        default:
            return ContentProblem(line: 2, "the frontmatter is not valid YAML: \(error)")
        }
    }
}

/// Remembers which keys the schema asked for, by path, to find the ones it did not.
private final class FrontmatterReader {
    let schema: String
    private var asked: [String: Set<String>] = [:]
    /// Mappings read as dictionaries, whose keys are data.
    private var open: Set<String> = []

    init(schema: String) { self.schema = schema }

    func ask(_ key: String, at path: [String]) { asked[path.joined(separator: "."), default: []].insert(key) }
    func openKeys(at path: [String]) { open.insert(path.joined(separator: ".")) }

    /// Keys the schema has not asked for so far.
    func unread(in mapping: Node.Mapping, at path: [String]) -> [Node] {
        let place = path.joined(separator: ".")
        // Never asked anything: read whole, by a type that decodes itself some other way.
        guard !open.contains(place), let asked = asked[place] else { return [] }
        return mapping.map(\.key).filter { !asked.contains($0.string ?? "") }
    }

    func unreadKeys(in node: Node, at path: [String] = []) -> [ContentProblem] {
        if let mapping = node.mapping {
            let place = path.joined(separator: ".")
            let here = unread(in: mapping, at: path).map { key -> ContentProblem in
                let name = key.string ?? "?"
                let known = asked[place, default: []].sorted()
                let position = Frontmatter.position(key)
                let hint = nearest(name, in: known).map { "did you mean `\($0)`?" } ?? "it has \(known.map { "`\($0)`" }.joined(separator: ", "))"
                return ContentProblem(line: position.line, column: position.column, "\(schema) has no `\((path + [name]).joined(separator: "."))`; \(hint)")
            }
            return here + mapping.flatMap { unreadKeys(in: $0.value, at: path + [$0.key.string ?? "?"]) }
        }
        return node.sequence?.enumerated().flatMap { unreadKeys(in: $0.element, at: path + [String($0.offset)]) } ?? []
    }

    /// The candidate a typo away from `name`.
    func nearest(_ name: String, in candidates: [String]) -> String? {
        candidates.map { ($0, distance(name.lowercased(), $0.lowercased())) }
            .filter { $0.1 <= max(1, name.count / 3) }.min { $0.1 < $1.1 }?.0
    }

    /// Edits that turn one word into the other, counting two swapped letters as one.
    private func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var rows = [Array(0...b.count)]
        for i in 0..<a.count {
            var row = [i + 1]
            for j in 0..<b.count {
                var best = min(rows[i][j + 1] + 1, row[j] + 1, rows[i][j] + (a[i] == b[j] ? 0 : 1))
                if i > 0, j > 0, a[i] == b[j - 1], a[i - 1] == b[j] { best = min(best, rows[i - 1][j - 1] + 1) }
                row.append(best)
            }
            rows.append(row)
        }
        return rows[a.count][b.count]
    }
}

/// Decodes a YAML node, with errors that say where in the file the value is and what it
/// should look like. Yams has a decoder of its own, whose errors have no line numbers and
/// which ignores keys the type does not have.
private struct FrontmatterDecoder: Decoder {
    let node: Node
    let path: [String]
    let reader: FrontmatterReader

    var codingPath: [any CodingKey] { path.map { Key(stringValue: $0) } }
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    func problem(_ message: String) -> ContentProblem {
        let position = Frontmatter.position(node)
        return ContentProblem(line: position.line, column: position.column, message)
    }

    var name: String { path.isEmpty ? "the frontmatter" : "`\(path.joined(separator: "."))`" }

    /// `name` is not `wanted`: "`date` is "tomorrow", but it must be …".
    func mismatch(_ wanted: String) -> ContentProblem {
        if let scalar = node.scalar {
            return problem("\(name) \(isNull ? "is empty" : "is \"\(scalar.string)\""), but it must be \(wanted)")
        }
        return problem("\(name) is \(node.sequence != nil ? "a list" : "a group of keys"), but it must be \(wanted)")
    }

    var isNull: Bool {
        guard let scalar = node.scalar, scalar.style == .plain || scalar.style == .any else { return false }
        return ["", "~", "null", "Null", "NULL"].contains(scalar.string)
    }

    func value<T: Decodable>(as type: T.Type) throws -> T {
        switch type {
        case is Date.Type:
            guard let text = node.scalar?.string, let date = FrontmatterDate.parse(text) else {
                throw mismatch("a date like 2026-10-14, or a time like 2026-10-14T09:30:00Z")
            }
            return date as! T
        case is URL.Type:
            guard let text = node.scalar?.string, !text.isEmpty, let url = URL(string: text) else { throw mismatch("a URL") }
            return url as! T
        case is Decimal.Type:
            guard let text = node.scalar?.string, Double(text) != nil, let number = Decimal(string: text) else { throw mismatch("a number") }
            return number as! T
        default: break
        }
        do {
            return try T(from: self)
        } catch let problem as ContentProblem {
            throw problem
        } catch let error as DecodingError {
            // An enum's raw value, or a check the type makes itself.
            if let enumeration = type as? any CaseIterable.Type, let cases = Self.rawValues(enumeration) {
                throw mismatch("one of \(cases.joined(separator: ", "))")
            }
            if case .dataCorrupted(let context) = error { throw problem("\(name): \(context.debugDescription)") }
            throw problem("\(name) can't be read as \(type)")
        } catch {
            throw problem("\(name): \(error)")
        }
    }

    private static func rawValues<C: CaseIterable>(_ type: C.Type) -> [String]? {
        let values = type.allCases.compactMap { ($0 as? any RawRepresentable).map { "\($0.rawValue)" } }
        return values.isEmpty ? nil : values
    }

    func container<K: CodingKey>(keyedBy type: K.Type) throws -> KeyedDecodingContainer<K> {
        guard let mapping = node.mapping else { throw mismatch("a group of keys") }
        return KeyedDecodingContainer(Keyed<K>(decoder: self, mapping: mapping))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard let sequence = node.sequence else {
            throw mismatch("a list, like [\(node.scalar.map { isNull ? "a, b" : $0.string } ?? "a, b")]")
        }
        return Unkeyed(decoder: self, nodes: Array(sequence))
    }

    func singleValueContainer() -> any SingleValueDecodingContainer { Single(decoder: self) }

    struct Keyed<K: CodingKey>: KeyedDecodingContainerProtocol {
        let decoder: FrontmatterDecoder
        let mapping: Node.Mapping
        var codingPath: [any CodingKey] { decoder.codingPath }

        /// Only a type that takes any key, such as a dictionary, asks for them all.
        var allKeys: [K] {
            decoder.reader.openKeys(at: decoder.path)
            return mapping.compactMap { $0.key.string.flatMap(K.init(stringValue:)) }
        }

        func node(_ key: K) -> Node? {
            decoder.reader.ask(key.stringValue, at: decoder.path)
            return mapping.first { $0.key.string == key.stringValue }?.value
        }

        func child(_ key: K) throws -> FrontmatterDecoder {
            guard let node = node(key) else {
                let full = (decoder.path + [key.stringValue]).joined(separator: ".")
                let unread = decoder.reader.unread(in: mapping, at: decoder.path).compactMap(\.string)
                let hint = decoder.reader.nearest(key.stringValue, in: unread).map { "; is `\($0)` a misspelling of it?" } ?? ""
                throw decoder.problem("`\(full)` is missing, and \(decoder.reader.schema) needs it\(hint)")
            }
            return FrontmatterDecoder(node: node, path: decoder.path + [key.stringValue], reader: decoder.reader)
        }

        func contains(_ key: K) -> Bool { node(key) != nil }
        func decodeNil(forKey key: K) throws -> Bool { try child(key).isNull }
        func decode<T: Decodable>(_ type: T.Type, forKey key: K) throws -> T { try child(key).value(as: type) }
        func nestedContainer<N: CodingKey>(keyedBy type: N.Type, forKey key: K) throws -> KeyedDecodingContainer<N> { try child(key).container(keyedBy: type) }
        func nestedUnkeyedContainer(forKey key: K) throws -> any UnkeyedDecodingContainer { try child(key).unkeyedContainer() }
        func superDecoder() throws -> any Decoder { decoder }
        func superDecoder(forKey key: K) throws -> any Decoder { try child(key) }
    }

    struct Unkeyed: UnkeyedDecodingContainer {
        let decoder: FrontmatterDecoder
        let nodes: [Node]
        var currentIndex = 0

        init(decoder: FrontmatterDecoder, nodes: [Node]) {
            self.decoder = decoder
            self.nodes = nodes
        }

        var codingPath: [any CodingKey] { decoder.codingPath }
        var count: Int? { nodes.count }
        var isAtEnd: Bool { currentIndex >= nodes.count }

        private func child() throws -> FrontmatterDecoder {
            guard !isAtEnd else { throw decoder.problem("\(decoder.name) needs more than \(nodes.count) items") }
            return FrontmatterDecoder(node: nodes[currentIndex], path: decoder.path + [String(currentIndex)], reader: decoder.reader)
        }

        mutating func decodeNil() throws -> Bool {
            guard try child().isNull else { return false }
            currentIndex += 1
            return true
        }

        mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
            let value = try child().value(as: type)
            currentIndex += 1
            return value
        }

        mutating func nestedContainer<N: CodingKey>(keyedBy type: N.Type) throws -> KeyedDecodingContainer<N> {
            defer { currentIndex += 1 }
            return try child().container(keyedBy: type)
        }

        mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
            defer { currentIndex += 1 }
            return try child().unkeyedContainer()
        }

        mutating func superDecoder() throws -> any Decoder {
            defer { currentIndex += 1 }
            return try child()
        }
    }

    struct Single: SingleValueDecodingContainer {
        let decoder: FrontmatterDecoder
        var codingPath: [any CodingKey] { decoder.codingPath }

        func decodeNil() -> Bool { decoder.isNull }

        private func scalar(_ wanted: String) throws -> String {
            guard let scalar = decoder.node.scalar, !decoder.isNull else { throw decoder.mismatch(wanted) }
            return scalar.string
        }

        func decode(_ type: String.Type) throws -> String { try scalar("text") }

        func decode(_ type: Bool.Type) throws -> Bool {
            switch try scalar("true or false") {
            case "true": return true
            case "false": return false
            default: throw decoder.mismatch("true or false")
            }
        }

        private func number<T: LosslessStringConvertible>(_ wanted: String) throws -> T {
            guard let value = T(try scalar(wanted)) else { throw decoder.mismatch(wanted) }
            return value
        }

        func decode(_ type: Double.Type) throws -> Double { try number("a number") }
        func decode(_ type: Float.Type) throws -> Float { try number("a number") }
        func decode(_ type: Int.Type) throws -> Int { try number("a whole number") }
        func decode(_ type: Int8.Type) throws -> Int8 { try number("a whole number") }
        func decode(_ type: Int16.Type) throws -> Int16 { try number("a whole number") }
        func decode(_ type: Int32.Type) throws -> Int32 { try number("a whole number") }
        func decode(_ type: Int64.Type) throws -> Int64 { try number("a whole number") }
        func decode(_ type: UInt.Type) throws -> UInt { try number("a whole number") }
        func decode(_ type: UInt8.Type) throws -> UInt8 { try number("a whole number") }
        func decode(_ type: UInt16.Type) throws -> UInt16 { try number("a whole number") }
        func decode(_ type: UInt32.Type) throws -> UInt32 { try number("a whole number") }
        func decode(_ type: UInt64.Type) throws -> UInt64 { try number("a whole number") }
        func decode<T: Decodable>(_ type: T.Type) throws -> T { try decoder.value(as: type) }
    }
}

/// Dates as people write them in frontmatter: a day, or a time with its zone.
enum FrontmatterDate {
    static func parse(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.map(\.count) == [4, 2, 2],
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day)
        // February 30 would otherwise become March 2.
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }
}
#endif
