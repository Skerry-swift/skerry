/// How a route is produced: written to `dist/` at build time, or rendered per request.
/// It is not declared on the route: the page type decides (`Site.rendering(of:)`).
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
    /// Old URLs and where they go now. Each entry becomes a 308 (see `RouteChange`).
    static var history: [RouteHistoryEntry<Self>] { get }
    /// The route one level up, for breadcrumbs. Defaults to ``pathParent``, the nearest
    /// shorter path that is also a route. Implement it to name a different parent, for
    /// example a section page whose URL is not a prefix:
    ///
    /// ```swift
    /// extension Route {
    ///     var parent: Route? {
    ///         switch self {
    ///         case .post: .blog
    ///         default: pathParent
    ///         }
    ///     }
    /// }
    /// ```
    var parent: Self? { get }
}

public extension Routable {
    static var history: [RouteHistoryEntry<Self>] { [] }

    var parent: Self? { pathParent }

    /// The nearest shorter path that parses as a route: `/docs/guides/install/` looks at
    /// `/docs/guides/`, then `/docs/`, then `/`. Query items are dropped. `nil` for the
    /// root, or when no shorter path is a route.
    var pathParent: Self? {
        var segments = location.segments
        while !segments.isEmpty {
            segments.removeLast()
            if let route = Self(location: RouteLocation(segments)), route != self { return route }
        }
        return nil
    }

    /// This route's ancestors, root first, by following `parent`. Stops at a cycle or after
    /// 32 levels, so a hand-written `parent` cannot loop forever.
    var ancestors: [Self] {
        var chain: [Self] = []
        var seen: Set<Self> = [self]
        var next = parent
        while let route = next, chain.count < 32, seen.insert(route).inserted {
            chain.append(route)
            next = route.parent
        }
        return chain.reversed()
    }

    /// The root-relative, percent-encoded URL path, for example `/posts/hello/`.
    var path: String { location.href }
}
