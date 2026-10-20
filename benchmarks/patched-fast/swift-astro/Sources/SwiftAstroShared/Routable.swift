/// How a route is produced: written to `dist/` at build time, or rendered per request.
public enum Rendering: Sendable, Hashable {
    /// Rendered once by the static build. The default.
    case prerender
    /// Rendered by the server on every request.
    case onDemand
}

/// A site's route enum. Each case is one URL; links take a case, never a string.
///
/// ```swift
/// enum Route: Routable {
///     case home
///     case post(slug: String)
///
///     var location: RouteLocation {
///         switch self {
///         case .home: []
///         case .post(let slug): ["posts", slug]
///         }
///     }
///
///     init?(location: RouteLocation) {
///         if location.matches() { self = .home }
///         else if let p = location.match("posts", .slot) { self = .post(slug: p[0]) }
///         else { return nil }
///     }
/// }
/// ```
///
/// `location` and `init?(location:)` must agree; `SwiftAstroTesting` checks the round trip
/// for every route the site renders.
public protocol Routable: Hashable, Sendable {
    /// Path segments (unencoded) and query items for this route.
    var location: RouteLocation { get }
    /// Parses a request location back into a route, or `nil` when no case matches.
    init?(location: RouteLocation)
    /// `.prerender` unless the case says otherwise.
    var rendering: Rendering { get }
    /// Old URLs and where they go now. Each entry becomes a 301 (see `RouteChange`).
    static var history: [RouteHistoryEntry<Self>] { get }
}

public extension Routable {
    var rendering: Rendering { .prerender }
    static var history: [RouteHistoryEntry<Self>] { [] }

    /// The root-relative, percent-encoded URL path, for example `/posts/hello/`.
    var path: String { location.href }
}
