import Foundation

/// A feature module plugged into a site, such as `SkerryAssets` for images and fonts.
/// Features that only some sites use live in their own modules, so sites without them
/// never compile them; the core reaches them only through these hooks.
///
/// A module stores one value per extension type on the site (``Site/siteExtension(_:)`` and
/// ``Site/setSiteExtension(_:)``) and usually exposes its settings as properties on `Site`.
public protocol SiteExtension: Sendable {
    /// Hashed files the site serves at their `href` and the build copies, such as fonts.
    var assets: [PublicAsset] { get }
    /// Stylesheets every page links, before the site's own.
    var stylesheets: [PublicAsset] { get }
    /// Preload links for a page type, and problems with what it declares.
    func head(for pageType: Any.Type) -> PageHead
    /// `image:image` locations for a page, from what it recorded while rendering.
    func sitemapImages(for records: [any Sendable], baseURL: String) -> [String]
    /// The static build's step: writes files for what the rendered pages recorded, after
    /// every page has rendered and before budgets are checked.
    func build(_ pages: [RenderedPageRecords], output: any BuildOutput, context: ExtensionBuildContext) async throws -> ExtensionBuildResult
    /// Answers a request the extension owns, or returns nil.
    func respond(to path: String, request: RequestInfo, context: ExtensionServeContext) async -> ServedResponse?
    /// Answers a `POST` to an on-demand route, or returns nil. A root-relative `Location` gets
    /// the site's base path. Prerendered routes never receive one.
    func respond(toPost request: RequestInfo, context: ExtensionPostContext) async -> ServedResponse?
    /// Answers a `POST` to a path the extension owns, or returns nil.
    func respond(toPost request: RequestInfo, at path: String, context: ExtensionServeContext) async -> ServedResponse?
    /// Takes over the body of a `POST` to an on-demand route while it arrives, or returns nil to
    /// have it read into memory first, up to ``SiteServer/maxBodySize``.
    func receiver(for request: RequestInfo, context: ExtensionPostContext) async -> (any BodyReceiver)?
    /// Runs a command the extension adds to the site's executable, such as `db migrate`, or
    /// returns false.
    func run(command arguments: [String], stage: Stage) async throws -> Bool
    /// Called once when the site's command ends, to close connections.
    func shutdown() async
    /// Configuration mistakes: errors in the static build, and, with `serving`, reasons a
    /// production server refuses to start.
    func problems(stage: Stage, serving: Bool) -> [String]
}

public extension SiteExtension {
    var assets: [PublicAsset] { [] }
    var stylesheets: [PublicAsset] { [] }
    func head(for pageType: Any.Type) -> PageHead { PageHead() }
    func sitemapImages(for records: [any Sendable], baseURL: String) -> [String] { [] }
    func build(_ pages: [RenderedPageRecords], output: any BuildOutput, context: ExtensionBuildContext) async throws -> ExtensionBuildResult {
        ExtensionBuildResult()
    }
    func respond(to path: String, request: RequestInfo, context: ExtensionServeContext) async -> ServedResponse? { nil }
    func respond(toPost request: RequestInfo, context: ExtensionPostContext) async -> ServedResponse? { nil }
    func respond(toPost request: RequestInfo, at path: String, context: ExtensionServeContext) async -> ServedResponse? { nil }
    func receiver(for request: RequestInfo, context: ExtensionPostContext) async -> (any BodyReceiver)? { nil }
    func run(command arguments: [String], stage: Stage) async throws -> Bool { false }
    func shutdown() async {}
    func problems(stage: Stage, serving: Bool) -> [String] { [] }
}

/// What an extension adds to one page's `<head>`.
public struct PageHead: Sendable {
    public var preloads: [Preload]
    /// Turned into build errors naming the page type.
    public var problems: [String]

    public init(preloads: [Preload] = [], problems: [String] = []) {
        self.preloads = preloads
        self.problems = problems
    }
}

/// `<link rel="preload">` for a hashed asset. Preloads count as requests in budgets.
public struct Preload: Sendable, Hashable {
    public let asset: PublicAsset
    /// The `as` value, such as `font`.
    public let kind: String
    public let crossOrigin: Bool

    public init(_ asset: PublicAsset, as kind: String, crossOrigin: Bool) {
        self.asset = asset
        self.kind = kind
        self.crossOrigin = crossOrigin
    }
}

/// What one page recorded while rendering, for an extension's build step. `path` is nil
/// for the status pages (`404.html`, `500.html`).
public struct RenderedPageRecords: Sendable {
    public let path: String?
    public let records: [any Sendable]
}

/// Where a build writes, for extensions.
public protocol BuildOutput: Sendable {
    /// Writes `data` at `path` inside the output directory, unless it is already there.
    func write(_ data: Data, to path: String) throws
    /// Shares a cached file at `path` (a clone or hard link, else a copy); returns its size.
    func link(_ source: URL, to path: String) throws -> Int
}

public struct ExtensionBuildContext: Sendable {
    public let outputDirectory: URL
    /// Tasks to run at once.
    public let concurrency: Int
    /// The command-line arguments of `build`, for extension options such as `--image-cache`.
    public let arguments: [String]
}

public struct ExtensionBuildResult: Sendable {
    /// Build errors.
    public var problems: [String]
    /// Budget contributors by page path.
    public var contributors: [String: [RouteWeight.Contributor]]
    /// Lines for the build's printed report.
    public var notes: [String]
    /// Counts for tests and tooling, such as `images.encoded`.
    public var counters: [String: Int]

    public init(problems: [String] = [], contributors: [String: [RouteWeight.Contributor]] = [:], notes: [String] = [], counters: [String: Int] = [:]) {
        self.problems = problems
        self.contributors = contributors
        self.notes = notes
        self.counters = counters
    }
}

/// Something that belongs to a site and can reach its extensions: the contexts that a page's
/// `load` and an action's handler get. Extension modules add their own properties to it, as
/// SkerryDatabase adds `context.db`.
public protocol SiteContext: Sendable {
    var stage: Stage { get }
    func siteExtension<T: SiteExtension>(_ type: T.Type) -> T?
}

extension PrerenderContext: SiteContext {
    public var stage: Stage { site.stage }
    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? { site.siteExtension(type) }
}

extension RequestContext: VisitorContext {
    public var stage: Stage { site.stage }
    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? { site.siteExtension(type) }
}

public struct ExtensionServeContext: SiteContext {
    /// The built directory in production; nil in development, where the extension may
    /// produce the response itself.
    public let prebuiltDirectory: URL?
    /// Headers for hashed, cache-forever assets.
    public let assetHeaders: [(String, String)]
    /// The site's stage.
    public let stage: Stage
    public let siteName: String
    /// The site's URL, without a trailing slash.
    public let baseURL: String
    /// Runs the site's middleware for a request without a route, starting from `values`. An
    /// extension that acts for a visitor calls it first; it throws to refuse them.
    public let visitor: @Sendable (_ request: RequestInfo, _ values: ContextValues) async throws -> Visitor
    public let cache: RouteCache
    public let log: @Sendable (String) -> Void
    /// The on-demand route at a path, with any query, as this request's visitor would get it;
    /// nil when there is none. The cache is not asked.
    package let onDemandRoute: @Sendable (_ path: String, _ request: RequestInfo) -> ServedRoute?
    let extensions: [any SiteExtension]

    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? { extensions.lazy.compactMap { $0 as? T }.first }
}

/// An on-demand route that an extension can render for a visitor.
package struct ServedRoute: Sendable {
    package let path: String
    /// See ``Site/basePath``.
    package let basePath: String
    /// Runs the site's middleware and checks the route's requirements; it throws to refuse.
    package let visitor: @Sendable () async throws -> Visitor
    /// Renders the page, and says whether every visitor may get this copy.
    package let render: @Sendable (Visitor) async throws -> (page: RenderedPage, isForEveryone: Bool)
}

/// What an extension sees when a form posts to an on-demand route.
public struct ExtensionPostContext: SiteContext {
    /// The route posted to.
    public let route: any Routable
    public let stage: Stage
    /// The site's URL, without a trailing slash.
    public let baseURL: String
    /// The path of the site's root; see ``Site/basePath``.
    public let basePath: String
    /// Runs the site's middleware and checks the route's requirements. An extension calls it
    /// before it acts on a post; it throws to refuse the visitor.
    public let visitor: @Sendable (_ request: RequestInfo) async throws -> Visitor
    /// Where to sign in for this route, if the site says.
    public let signIn: (any Routable)?
    /// Renders the route's page for `request`, as a GET would; nil when it does not answer
    /// with a page.
    public let render: @Sendable (_ request: RequestInfo) async -> RenderedPage?
    /// The site's error page, with status 500.
    public let errorResponse: @Sendable () async -> ServedResponse
    public let cache: RouteCache
    public let log: @Sendable (String) -> Void
    let extensions: [any SiteExtension]

    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? { extensions.lazy.compactMap { $0 as? T }.first }
}

/// What the page being rendered can reach: its site's extensions and stage, and a place to
/// record what it used. Valid only inside rendering.
public enum PageRendering {
    /// Records a value for extensions' build and sitemap steps (`RenderedPage.records`).
    public static func record(_ value: any Sendable) {
        RenderContext.current?.record(value)
    }

    /// The current site's extension of type `T`, if it has one.
    public static func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? {
        RenderContext.current?.extensions.lazy.compactMap { $0 as? T }.first
    }

    /// The current site's stage, or nil outside rendering.
    public static var stage: Stage? { RenderContext.current?.stage }

    /// The URL path for a path relative to the site's root, such as an asset's `href`,
    /// with the site's ``Site/basePath`` in front; the path unchanged outside rendering.
    public static func href(_ path: String) -> String {
        RenderContext.current?.href(path) ?? path
    }

    /// The request an on-demand page answers; nil in a prerendered page and outside rendering.
    public static var request: RequestInfo? { RenderContext.current?.request }

    /// The path, with any query, of the route being rendered, relative to the site's root.
    public static var currentPath: String? { RenderContext.current?.currentPath }

    /// Adds a header, such as `Set-Cookie`, to the response of an on-demand page. A page that
    /// sets a cookie is never stored in a cache.
    public static func addResponseHeader(_ name: String, _ value: String) {
        RenderContext.current?.addResponseHeader(name, value)
    }

    /// Sends the page with `Cache-Control: no-store`, whatever its cache policy says, because
    /// it holds something made for this visitor.
    public static func preventCaching() {
        RenderContext.current?.preventCaching()
    }

    /// An id no other element on the page got from here: `base`, then `base-2`.
    public static func uniqueID(_ base: String) -> String {
        RenderContext.current?.uniqueID(base) ?? base
    }

    /// One value per type and page, made on first use.
    package static func shared<T: Sendable>(_ type: T.Type, create: () -> T) -> T {
        RenderContext.current?.sharedValue(type, create: create) ?? create()
    }

    /// Adds a rule to the page's generated stylesheet and returns its class name.
    package static func generatedClass(_ name: String, css: String) -> String {
        RenderContext.current?.recordLayout([LayoutRule(name, css)])
        return name
    }

    /// The level the next section's heading gets: one below the heading above it.
    package static var nextHeadingLevel: Int { Outline.current.child().level }

    /// Records a heading's id, which links to it are checked against.
    package static func recordAnchor(_ id: String) {
        RenderContext.current?.recordAnchor(id)
    }

    /// The `href` for a root-relative path written as text, as in Markdown. A path that is one
    /// of the site's routes counts as a link to it, checked like ``Link``'s, and gets its
    /// canonical form; nil when it is neither a route nor a file the site serves.
    package static func link(toPath path: String) -> String? {
        guard let context = RenderContext.current, let resolve = context.resolveLink else { return href(path) }
        return resolve(path, context)
    }

    /// Reports a problem with the page: a build error, and a logged error on the server.
    public static func problem(_ message: String) {
        RenderContext.current?.contentModel(message)
    }
}

extension Site {
    /// The extension of type `T`, if one is set.
    public func siteExtension<T: SiteExtension>(_ type: T.Type) -> T? {
        extensions.lazy.compactMap { $0 as? T }.first
    }

    /// Sets the extension of `value`'s type, replacing one already set.
    public mutating func setSiteExtension<T: SiteExtension>(_ value: T) {
        extensions.removeAll { $0 is T }
        extensions.append(value)
    }

    package mutating func removeSiteExtension<T: SiteExtension>(_ type: T.Type) {
        extensions.removeAll { $0 is T }
    }

    /// The site's `Public/` files plus every extension's assets.
    var allAssets: [PublicAsset] {
        guard !extensions.isEmpty else { return assets }
        var seen = Set(assets.map(\.href))
        return assets + extensions.flatMap(\.assets).filter { seen.insert($0.href).inserted }
    }

    /// Extension stylesheets, then the site's own.
    var allStylesheets: [PublicAsset] {
        extensions.flatMap(\.stylesheets) + stylesheets
    }
}
