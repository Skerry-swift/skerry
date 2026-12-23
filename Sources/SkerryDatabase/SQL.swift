#if Database
import Foundation

/// A value a query sends or a row holds.
public enum SQLValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)
    /// SQLite keeps dates as ISO 8601 text in UTC, to the millisecond.
    case date(Date)
    /// SQLite keeps UUIDs as lowercase text.
    case uuid(UUID)
}

/// A type that can be interpolated into ``SQL``.
public protocol SQLConvertible {
    var sqlValue: SQLValue { get }
}

extension String: SQLConvertible { public var sqlValue: SQLValue { .text(self) } }
extension Bool: SQLConvertible { public var sqlValue: SQLValue { .bool(self) } }
extension Int: SQLConvertible { public var sqlValue: SQLValue { .int(Int64(self)) } }
extension Int64: SQLConvertible { public var sqlValue: SQLValue { .int(self) } }
extension Int32: SQLConvertible { public var sqlValue: SQLValue { .int(Int64(self)) } }
extension Double: SQLConvertible { public var sqlValue: SQLValue { .double(self) } }
extension Data: SQLConvertible { public var sqlValue: SQLValue { .blob(self) } }
extension Date: SQLConvertible { public var sqlValue: SQLValue { .date(self) } }
extension UUID: SQLConvertible { public var sqlValue: SQLValue { .uuid(self) } }
extension Optional: SQLConvertible where Wrapped: SQLConvertible {
    public var sqlValue: SQLValue { self?.sqlValue ?? .null }
}

/// A statement whose interpolated values are sent apart from its text, so they can never
/// change what it does:
///
///     "SELECT id, total FROM orders WHERE customer = \(id)"
///
/// `\(list: ids)` writes several values, for `IN (…)`. `\(unsafe: column)` writes text as it
/// is; never give it anything a visitor sent.
public struct SQL: Sendable, ExpressibleByStringInterpolation {
    enum Part: Sendable { case text(String), value(SQLValue) }
    let parts: [Part]

    public struct StringInterpolation: StringInterpolationProtocol {
        var parts: [Part] = []

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) {
            if !literal.isEmpty { parts.append(.text(literal)) }
        }

        public mutating func appendInterpolation(_ value: some SQLConvertible) {
            parts.append(.value(value.sqlValue))
        }

        /// An enum by its raw value.
        public mutating func appendInterpolation<T: RawRepresentable>(_ value: T) where T.RawValue: SQLConvertible {
            parts.append(.value(value.rawValue.sqlValue))
        }

        /// Comma-separated values. An empty list matches nothing in `IN (…)`.
        public mutating func appendInterpolation(list values: [some SQLConvertible]) {
            guard !values.isEmpty else { return parts.append(.text("NULL")) }
            for (index, value) in values.enumerated() {
                if index > 0 { parts.append(.text(", ")) }
                parts.append(.value(value.sqlValue))
            }
        }

        /// Another piece of SQL, with its values.
        public mutating func appendInterpolation(_ sql: SQL) { parts += sql.parts }

        public mutating func appendInterpolation(unsafe text: String) { parts.append(.text(text)) }
    }

    public init(stringLiteral value: String) { parts = [.text(value)] }
    public init(stringInterpolation: StringInterpolation) { parts = stringInterpolation.parts }

    /// The text with the dialect's placeholders, and the values they stand for.
    func rendered(for dialect: SQLDialect) -> (text: String, values: [SQLValue]) {
        var text = "", values: [SQLValue] = []
        for part in parts {
            switch part {
            case .text(let literal): text += literal
            case .value(let value):
                values.append(value)
                text += dialect == .postgres ? "$\(values.count)" : "?"
            }
        }
        return (text, values)
    }
}

public enum SQLDialect: Sendable { case sqlite, postgres }

/// A row's columns in order.
public struct SQLRow: Sendable, Equatable {
    public let columns: [String]
    public let values: [SQLValue]

    public init(columns: [String], values: [SQLValue]) {
        self.columns = columns
        self.values = values
    }

    public subscript(column: String) -> SQLValue? {
        columns.firstIndex(of: column).map { values[$0] }
    }

    /// Decodes a flat `Codable` type by column name, where `placedAt` also matches
    /// `placed_at`; a single value, such as an `Int`, takes the first column. A property that
    /// is itself a struct or an array is read from a JSON column.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if let first = values.first, let value = try ValueReader(first, path: []).primitive(type) { return value }
        return try T(from: RowDecoder(row: self))
    }
}

private struct RowDecoder: Decoder {
    let row: SQLRow
    var codingPath: [any CodingKey] { [] }
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(RowContainer(row: row))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "a row decodes into a struct or a single value, not an array"))
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        guard let first = row.values.first else { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "the row has no columns")) }
        return ValueReader(first, path: [])
    }
}

private struct RowContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let row: SQLRow
    var codingPath: [any CodingKey] { [] }
    var allKeys: [Key] { row.columns.compactMap(Key.init(stringValue:)) }

    private func value(_ key: Key) -> SQLValue? {
        row[key.stringValue] ?? row[Self.snakeCase(key.stringValue)]
    }

    private func reader(_ key: Key) throws -> ValueReader {
        guard let value = value(key) else {
            throw DecodingError.keyNotFound(key, .init(codingPath: [], debugDescription: "no column \(key.stringValue); the row has \(row.columns.joined(separator: ", "))"))
        }
        return ValueReader(value, path: [key])
    }

    func contains(_ key: Key) -> Bool { value(key) != nil }
    func decodeNil(forKey key: Key) throws -> Bool { try reader(key).decodeNil() }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try reader(key).decode(type) }

    func nestedContainer<Nested: CodingKey>(keyedBy type: Nested.Type, forKey key: Key) throws -> KeyedDecodingContainer<Nested> { throw nested(key) }
    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer { throw nested(key) }
    func superDecoder() throws -> any Decoder { RowDecoder(row: row) }
    func superDecoder(forKey key: Key) throws -> any Decoder { try reader(key) }

    private func nested(_ key: Key) -> DecodingError {
        .dataCorrupted(.init(codingPath: [key], debugDescription: "rows are flat; decode the property's own type instead"))
    }

    static func snakeCase(_ name: String) -> String {
        let characters = Array(name)
        var out = ""
        for (index, character) in characters.enumerated() {
            if character.isUppercase, index > 0 {
                let next = index + 1 < characters.count ? characters[index + 1] : "A"
                // `siteURL` is `site_url`, `htmlBody` is `html_body`.
                if !characters[index - 1].isUppercase || next.isLowercase { out += "_" }
            }
            out += character.lowercased()
        }
        return out
    }
}

/// Decodes one column's value.
private struct ValueReader: SingleValueDecodingContainer, Decoder {
    /// Thrown when a type wants more than one value, so the column must hold JSON.
    struct NeedsJSON: Error {}

    let value: SQLValue
    let codingPath: [any CodingKey]
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(_ value: SQLValue, path: [any CodingKey]) {
        self.value = value
        self.codingPath = path
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> { throw NeedsJSON() }
    func unkeyedContainer() throws -> any UnkeyedDecodingContainer { throw NeedsJSON() }
    func singleValueContainer() -> any SingleValueDecodingContainer { self }

    func decodeNil() -> Bool { value == .null }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if let primitive = try primitive(type) { return primitive }
        do {
            return try T(from: self)
        } catch is NeedsJSON {
            guard case .text(let json) = value else { throw mismatch(type) }
            return try JSONDecoder().decode(type, from: Data(json.utf8))
        }
    }

    /// Nil when `T` is not a type a column holds directly.
    func primitive<T>(_ type: T.Type) throws -> T? {
        func result(_ value: Any?) throws -> T {
            guard let value = value as? T else { throw mismatch(type) }
            return value
        }
        switch type {
        case is String.Type:
            return try result({ if case .text(let v) = value { v } else if case .uuid(let v) = value { v.uuidString.lowercased() } else { nil } }())
        case is Bool.Type:
            return try result({ switch value { case .bool(let v): v; case .int(0): false; case .int(1): true; default: nil } }())
        case let integer as any FixedWidthInteger.Type:
            guard case .int(let v) = value, let exact = Self.exactly(integer, v) else { throw mismatch(type) }
            return try result(exact)
        case is Double.Type: return try result(number)
        case is Float.Type: return try result(number.map { Float($0) })
        case is Decimal.Type:
            return try result({ switch value { case .text(let v): Decimal(string: v); case .int(let v): Decimal(v); case .double(let v): Decimal(v); default: nil } }())
        case is Date.Type:
            return try result({ switch value { case .date(let v): v; case .text(let v): SQLDate.parse(v); default: nil } }())
        case is Data.Type:
            return try result({ if case .blob(let v) = value { v } else { nil } }())
        case is UUID.Type:
            return try result({ switch value { case .uuid(let v): v; case .text(let v): UUID(uuidString: v); default: nil } }())
        case is URL.Type:
            return try result({ if case .text(let v) = value { URL(string: v) } else { nil } }())
        default: return nil
        }
    }

    private static func exactly<I: FixedWidthInteger>(_ type: I.Type, _ value: Int64) -> Any? { I(exactly: value) }

    private var number: Double? {
        switch value {
        case .double(let v): v
        case .int(let v): Double(v)
        case .text(let v): Double(v)  // NUMERIC arrives as text
        default: nil
        }
    }

    private func mismatch(_ type: Any.Type) -> DecodingError {
        // The kind of value, never the value: this text ends up in logs.
        let kind = switch value {
        case .null: "NULL"
        case .bool: "a boolean"
        case .int: "an integer"
        case .double: "a number"
        case .text: "text"
        case .blob: "bytes"
        case .date: "a date"
        case .uuid: "a UUID"
        }
        return .typeMismatch(type, .init(codingPath: codingPath, debugDescription: "the column holds \(kind), which does not fit \(type)"))
    }
}

/// Dates as SQLite text.
enum SQLDate {
    private static let precise = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let whole = Date.ISO8601FormatStyle()

    static func text(_ date: Date) -> String { date.formatted(precise) }

    /// ISO 8601, or what SQLite's `CURRENT_TIMESTAMP` and `CURRENT_DATE` write.
    static func parse(_ text: String) -> Date? {
        if let date = (try? precise.parse(text)) ?? (try? whole.parse(text)) { return date }
        if text.utf8.count == 10 { return try? whole.parse(text + "T00:00:00Z") }
        return try? whole.parse(text.replacingOccurrences(of: " ", with: "T") + "Z")
    }
}
#endif
