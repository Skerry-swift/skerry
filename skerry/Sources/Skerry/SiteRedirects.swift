import Foundation

/// A hand-written redirect from a URL no route owns, for `Site(redirects:)`. Route history
/// covers renamed and removed routes; these cover everything else, such as a short link
/// (`/go/docs`), an old URL that never was a route, or a campaign path.
///
/// ```swift
/// redirects: [
///     .permanent("/feed.rss", to: .feed),
///     .permanent("/blog/:slug", to: { .post(slug: $0["slug"]) }),
///     .temporary("/sale", to: .promo),
///     .external("/chat", to: "https://chat.example.com/invite"),
/// ]
/// ```
///
/// Permanent redirects answer 308 and temporary ones 307, on the server and in
/// `_redirects`; plain static hosts get a meta-refresh page. The build fails when a
/// redirect's path is also a current route, when two redirects (or a redirect and a route
/// history entry) share a path, when a prerendered target is not built, and on loops.
public struct SiteRedirect<Route: Routable>: Sendable {
    public enum Target: Sendable {
        case route(@Sendable (RouteCaptures) -> Route)
        /// An absolute `https:` or `http:` URL on another site.
        case external(String)
    }

    /// A literal path (`/sale`) or a pattern with `:name` captures (`/blog/:slug`).
    public let pattern: URLPattern
    public let target: Target
    public let permanent: Bool

    init(_ from: String, target: Target, permanent: Bool) {
        precondition(from.hasPrefix("/"), "a redirect's path must start with /, got \(from)")
        precondition(!from.contains("?") && !from.contains("#"), "a redirect's path cannot have a query or fragment, got \(from)")
        pattern = URLPattern(from)
        self.target = target
        self.permanent = permanent
    }

    /// 308 to a route.
    public static func permanent(_ from: String, to route: Route) -> Self {
        Self(from, target: .route({ _ in route }), permanent: true)
    }

    /// 308 to the route built from the pattern's captures.
    public static func permanent(_ from: String, to route: @escaping @Sendable (RouteCaptures) -> Route) -> Self {
        Self(from, target: .route(route), permanent: true)
    }

    /// 307 to a route.
    public static func temporary(_ from: String, to route: Route) -> Self {
        Self(from, target: .route({ _ in route }), permanent: false)
    }

    /// 307 to the route built from the pattern's captures.
    public static func temporary(_ from: String, to route: @escaping @Sendable (RouteCaptures) -> Route) -> Self {
        Self(from, target: .route(route), permanent: false)
    }

    /// A redirect to another site. Temporary unless `permanent` is true; only `https:` and
    /// `http:` URLs are accepted.
    public static func external(_ from: String, to url: String, permanent: Bool = false) -> Self {
        let lowered = url.lowercased()
        precondition(lowered.hasPrefix("https://") || lowered.hasPrefix("http://"), "an external redirect needs an https: or http: URL, got \(url)")
        return Self(from, target: .external(url), permanent: permanent)
    }

    /// The `Location` for captured values: a root-relative route path or the external URL.
    func location(_ captures: RouteCaptures) -> String {
        switch target {
        case .route(let make): make(captures).path
        case .external(let url): url
        }
    }

    /// The route the redirect lands on, when it is one of the site's.
    func route(_ captures: RouteCaptures) -> Route? {
        if case .route(let make) = target { return make(captures) }
        return nil
    }
}

extension Site {
    /// The first hand-written redirect matching a path, with its `Location`.
    func siteRedirect(for segments: [String]) -> (redirect: SiteRedirect<Route>, location: String)? {
        for redirect in redirects {
            if let captures = redirect.pattern.match(segments) { return (redirect, redirect.location(captures)) }
        }
        return nil
    }
}

/// Checks `Site(redirects:)` against the current routes and route history.
enum SiteRedirectCheck {
    static func problems<Route: Routable>(site: Site<Route>, built: [Route]) -> [String] {
        var problems: [String] = []
        var seen = Set(Route.history.map(\.pattern.description))
        for redirect in site.redirects {
            let pattern = redirect.pattern
            if !seen.insert(pattern.description).inserted {
                problems.append("redirect \(pattern) is declared twice (in Site(redirects:) or route history)")
            }
            if !pattern.hasCaptures {
                let segments = pattern.parts.map { if case .literal(let s) = $0 { s } else { "" } }
                if let current = Route(location: RouteLocation(segments)) {
                    problems.append("redirect \(pattern) shadows the current route \(current.path)")
                }
                let captures = RouteCaptures([:])
                if let target = redirect.route(captures) {
                    if site.rendering(of: target) == .prerender && !built.contains(target) {
                        problems.append("redirect \(pattern) goes to \(target.path), which no page builds")
                    }
                    if HistoryCheck.normalize(target.path) == HistoryCheck.normalize(pattern.description) {
                        problems.append("redirect \(pattern) goes to itself")
                    }
                }
            } else {
                let placeholders = pattern.parts.map { part in
                    switch part {
                    case .literal(let s): s
                    case .capture(let name): ":" + name
                    }
                }
                if let current = Route(location: RouteLocation(placeholders)) {
                    problems.append("redirect \(pattern) shadows the current route pattern \(current.path)")
                } else if let current = built.first(where: { pattern.match($0.location.segments) != nil }) {
                    problems.append("redirect \(pattern) shadows the current route \(current.path)")
                }
            }
        }
        return problems
    }

    /// The redirects for a host redirect file; patterns map to target patterns through
    /// `:name` placeholders, as route history does.
    static func redirects<Route: Routable>(for site: Site<Route>) -> [Redirect] {
        site.redirects.map { redirect in
            Redirect(from: redirect.pattern.description, to: redirect.location(redirect.pattern.placeholderCaptures), permanent: redirect.permanent)
        }
    }
}
