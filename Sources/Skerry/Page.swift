import Foundation

/// Renderable page content: head metadata plus body markup. Status pages (not found,
/// error) conform to this alone; routed pages conform to ``Page``.
public protocol PageContent<Route>: Sendable {
    associatedtype Route: Routable
    associatedtype Content: HTML

    var meta: PageMeta<Route> { get }
    @HTMLBuilder var content: Content { get }
}

/// A page is a Swift type: the route enum supplies its URL and rendering mode, `meta` its
/// head, and `content` its markup. `Page` owns `<html>`, `<head>`, `<body>`, the skip link
/// and `<main>`.
///
/// Conform to ``PrerenderedPage`` or ``OnDemandPage``, never to `Page` alone: the two
/// differ in what `load` can see, so a prerendered page cannot read a request.
public protocol Page<Route>: PageContent {
    /// The page's linkable heading ids. Defaults to none.
    associatedtype Anchors: PageAnchor = NoAnchors

    /// Extra security headers for this page type, such as cross-origin isolation.
    static var security: PageSecurity { get }
}

public extension Page {
    static var security: PageSecurity { .standard }
}

/// A page the static build renders once per route into `dist/`.
public protocol PrerenderedPage<Route>: Page {
    /// Every route this page renders in the static build.
    static func routes(in site: Site<Route>) async throws -> [Route]

    /// Loads the page for one of its routes. The context has no request, since the
    /// output is the same for every visitor. Throw ``PageError`` to pick the response.
    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> Self
}

/// A page the server renders for every request.
public protocol OnDemandPage<Route>: Page {
    /// On-demand routes that should appear in the sitemap. None by default.
    static func sitemapRoutes(in site: Site<Route>) async throws -> [Route]

    /// Loads the page for a request. Throw ``PageError`` to pick the response.
    static func load(_ route: Route, in context: RequestContext<Route>) async throws -> Self
}

public extension OnDemandPage {
    static func sitemapRoutes(in site: Site<Route>) async throws -> [Route] { [] }
}

extension Page {
    public static var anchorsType: ObjectIdentifier { ObjectIdentifier(Anchors.self) }
    public static var anchorsName: String { String(reflecting: Anchors.self) }
}

/// What a prerendered page's `load` can see: the site and the route, never a request.
public struct PrerenderContext<Route: Routable>: Sendable {
    public let site: Site<Route>
    public let route: Route
}

/// What an on-demand page's `load` can see, including the request.
public struct RequestContext<Route: Routable>: Sendable {
    public let site: Site<Route>
    public let route: Route
    public let request: RequestInfo
    /// Lets the server reuse the page for other visitors, and drops pages by tag.
    public let cache: PageCache
    /// What the site's middleware learned about the request.
    public let values: ContextValues

    init(site: Site<Route>, route: Route, request: RequestInfo, cache: PageCache = PageCache(routes: nil), values: ContextValues = ContextValues()) {
        self.site = site
        self.route = route
        self.request = request
        self.cache = cache
        self.values = values
    }

    /// True when the browser is prefetching (`Sec-Purpose: prefetch`), so side effects can wait.
    public var isPrefetch: Bool {
        request.header("sec-purpose")?.contains("prefetch") ?? false
    }
}

/// The parts of an HTTP request an on-demand page may read.
public struct RequestInfo: Sendable {
    public let method: String
    /// By lowercase name.
    public var headers: [String: String] { read("headers"); return allHeaders }
    /// The request body, empty for GET and HEAD. Servers refuse bodies over
    /// ``SiteServer/maxBodySize`` before they get here.
    public let body: Data
    /// The query string without its `?`, still percent-encoded.
    public var query: String? { read("the raw query"); return rawQuery }
    /// The IP address of the connection, when the server knows it. Behind a proxy it is the
    /// proxy's; see `Site.trustedProxies` in SkerryActions.
    public var clientAddress: String? { read("the client's address"); return address }

    /// Set when an extension took the body as it arrived; `body` is then empty.
    public internal(set) var receiver: (any BodyReceiver)?

    private let allHeaders: [String: String]
    private let rawQuery: String?
    private let address: String?
    /// Set while a page renders, to learn whether it depends on who asked.
    private var reads: RequestReads?

    private func read(_ name: String) { reads?.note(name) }

    func noting(_ reads: RequestReads) -> RequestInfo {
        var copy = self
        copy.reads = reads
        return copy
    }

    /// The same request without some headers.
    public func removingHeaders(_ names: String...) -> RequestInfo {
        RequestInfo(method: method, headers: allHeaders.filter { !names.contains($0.key) }, body: body, query: rawQuery, clientAddress: address)
    }

    public init(method: String, headers: [String: String], body: Data = Data(), query: String? = nil, clientAddress: String? = nil) {
        self.rawQuery = query
        self.address = clientAddress
        self.method = method
        self.allHeaders = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { $1 })
        self.body = body
    }

    public func header(_ name: String) -> String? {
        read("the \(name.lowercased()) header")
        return allHeaders[name.lowercased()]
    }

    /// The value of a cookie the browser sent; the first when a name repeats.
    public func cookie(_ name: String) -> String? {
        for pair in (header("cookie") ?? "").split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == name {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}

/// Thrown from `load` to choose the response instead of building status codes by hand.
public enum PageError: Error, Sendable {
    /// 404 on demand; fails the static build.
    case notFound
    /// 308 or 307 on demand; a redirect page in the static build.
    case redirect(to: any Routable, permanent: Bool)
    /// 401 on demand, or a redirect when `site.signIn` is set; fails the static build.
    case unauthorized
    /// 403 on demand: signing in would not help. Fails the static build.
    case forbidden
}
