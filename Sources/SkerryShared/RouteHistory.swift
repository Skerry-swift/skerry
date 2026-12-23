/// Values captured from an old URL pattern such as `/blog/:slug`.
public struct RouteCaptures: Sendable {
    public let values: [String: String]

    public init(_ values: [String: String]) {
        self.values = values
    }

    /// The captured segment. The name must appear in the pattern.
    public subscript(name: String) -> String {
        guard let value = values[name] else { fatalError("Route history pattern has no :\(name)") }
        return value
    }
}

/// An old URL pattern: literal segments plus `:name` captures, for example `/blog/:slug`.
public struct URLPattern: Sendable, Hashable, CustomStringConvertible {
    public enum Part: Sendable, Hashable {
        case literal(String)
        case capture(String)
    }

    public let parts: [Part]

    public init(_ pattern: String) {
        parts = pattern.split(separator: "/").map { segment in
            segment.hasPrefix(":") ? .capture(String(segment.dropFirst())) : .literal(String(segment))
        }
    }

    public var description: String {
        "/" + parts.map { part in
            switch part {
            case .literal(let s): s
            case .capture(let name): ":" + name
            }
        }.joined(separator: "/")
    }

    public var hasCaptures: Bool {
        parts.contains { if case .capture = $0 { true } else { false } }
    }

    /// Matches unencoded path segments and returns the captures.
    public func match(_ segments: [String]) -> RouteCaptures? {
        guard segments.count == parts.count else { return nil }
        var captures: [String: String] = [:]
        for (part, segment) in zip(parts, segments) {
            switch part {
            case .literal(let literal): if literal != segment { return nil }
            case .capture(let name): captures[name] = segment
            }
        }
        return RouteCaptures(captures)
    }

    /// Captures whose values are the `:name` placeholders themselves, so a mapping closure
    /// yields the target pattern for host redirect files (`/posts/:slug/`).
    public var placeholderCaptures: RouteCaptures {
        var values: [String: String] = [:]
        for case .capture(let name) in parts { values[name] = ":" + name }
        return RouteCaptures(values)
    }
}

/// One entry in a route enum's history. Every entry becomes a permanent redirect.
public struct RouteHistoryEntry<Route: Routable>: Sendable {
    public let pattern: URLPattern
    public let target: @Sendable (RouteCaptures) -> Route
    public let kind: Kind

    public enum Kind: Sendable {
        case renamed
        case removed
    }

    /// The route used to live at `pattern`; map its captures to the current route.
    public static func renamed(from pattern: String, to target: @escaping @Sendable (RouteCaptures) -> Route) -> Self {
        Self(pattern: URLPattern(pattern), target: target, kind: .renamed)
    }

    /// The page is gone; send visitors to `redirectTo` instead.
    public static func removed(_ pattern: String, redirectTo route: Route) -> Self {
        Self(pattern: URLPattern(pattern), target: { _ in route }, kind: .removed)
    }
}

public extension Routable {
    /// Lets `extension Route { static let history: [RouteChange] = [...] }` name the
    /// entry type without repeating the route type.
    typealias RouteChange = RouteHistoryEntry<Self>

    /// The first history entry matching an old path, with the route it now redirects to.
    static func historicalRedirect(for segments: [String]) -> (entry: RouteHistoryEntry<Self>, route: Self)? {
        for entry in history {
            if let captures = entry.pattern.match(segments) { return (entry, entry.target(captures)) }
        }
        return nil
    }
}
