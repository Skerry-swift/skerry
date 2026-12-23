/// The parts of a URL a route owns: path segments and query items, both unencoded.
///
/// Paths always end in a slash (`/posts/hello/`), matching the `posts/hello/index.html`
/// files the static build writes.
public struct RouteLocation: Hashable, Sendable, ExpressibleByArrayLiteral {
    public var segments: [String]
    public var query: [String: String]

    public init(_ segments: [String], query: [String: String] = [:]) {
        self.segments = segments
        self.query = query
    }

    public init(arrayLiteral elements: String...) {
        self.init(elements)
    }

    /// One part of a pattern passed to ``match(_:)``.
    public enum Pattern: Sendable, ExpressibleByStringLiteral {
        case literal(String)
        /// Matches any single segment and captures it.
        case slot

        public init(stringLiteral value: String) { self = .literal(value) }
    }

    /// Matches the segments against a pattern and returns the captured `.slot` values,
    /// or `nil` when the pattern does not match. Query items are ignored.
    public func match(_ pattern: Pattern...) -> [String]? {
        guard pattern.count == segments.count else { return nil }
        var captures: [String] = []
        for (part, segment) in zip(pattern, segments) {
            switch part {
            case .literal(let literal): if literal != segment { return nil }
            case .slot: captures.append(segment)
            }
        }
        return captures
    }

    /// True when the segments equal the given literals exactly.
    public func matches(_ literals: String...) -> Bool {
        literals == segments
    }

    /// The root-relative, percent-encoded path plus any query string.
    public var href: String {
        var result = "/"
        for segment in segments {
            result += PercentEncoding.encode(segment, allowed: .pathSegment) + "/"
        }
        if !query.isEmpty {
            result += "?" + query.sorted { $0.key < $1.key }
                .map { PercentEncoding.encode($0.key, allowed: .queryItem) + "=" + PercentEncoding.encode($0.value, allowed: .queryItem) }
                .joined(separator: "&")
        }
        return result
    }

    /// Parses a request path and optional query string (both still percent-encoded).
    /// Returns `nil` for malformed encodings and for `.` or `..` segments.
    public init?(path: String, query rawQuery: String? = nil) {
        var segments: [String] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            guard let decoded = PercentEncoding.decode(String(part)), decoded != ".", decoded != ".." else { return nil }
            segments.append(decoded)
        }
        var query: [String: String] = [:]
        if let rawQuery, !rawQuery.isEmpty {
            for pair in rawQuery.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = PercentEncoding.decode(String(kv[0]).replacingPlus()) ?? ""
                let value = kv.count > 1 ? (PercentEncoding.decode(String(kv[1]).replacingPlus()) ?? "") : ""
                if !key.isEmpty { query[key] = value }
            }
        }
        self.init(segments, query: query)
    }
}

extension String {
    fileprivate func replacingPlus() -> String {
        String(map { $0 == "+" ? " " : $0 })
    }
}

/// RFC 3986 percent-encoding without Foundation.
public enum PercentEncoding {
    public enum Allowed: Sendable {
        case pathSegment
        case queryItem

        func permits(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
                return true
            case UInt8(ascii: "!"), UInt8(ascii: "$"), UInt8(ascii: "'"), UInt8(ascii: "("), UInt8(ascii: ")"),
                 UInt8(ascii: "*"), UInt8(ascii: ","), UInt8(ascii: ";"), UInt8(ascii: ":"), UInt8(ascii: "@"):
                return self == .pathSegment
            default:
                return false
            }
        }
    }

    public static func encode(_ string: String, allowed: Allowed) -> String {
        var out = ""
        for byte in string.utf8 {
            if allowed.permits(byte) {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                out += "%" + hex(byte >> 4) + hex(byte & 0xF)
            }
        }
        return out
    }

    public static func decode(_ string: String) -> String? {
        var bytes: [UInt8] = []
        var iterator = Array(string.utf8).makeIterator()
        while let byte = iterator.next() {
            if byte == UInt8(ascii: "%") {
                guard let high = iterator.next().flatMap(nibble), let low = iterator.next().flatMap(nibble) else { return nil }
                bytes.append(high << 4 | low)
            } else {
                bytes.append(byte)
            }
        }
        return String(validating: bytes, as: UTF8.self)
    }

    private static func hex(_ nibble: UInt8) -> String {
        String(Unicode.Scalar(nibble < 10 ? nibble + 48 : nibble + 55))
    }

    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - 48
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - 87
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - 55
        default: nil
        }
    }
}
