import Foundation

/// A feature module plugged into a site, such as `SwiftAstroAssets` for images and fonts.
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

public struct ExtensionServeContext: Sendable {
    /// The built directory in production; nil in development, where the extension may
    /// produce the response itself.
    public let prebuiltDirectory: URL?
    /// Headers for hashed, cache-forever assets.
    public let assetHeaders: [(String, String)]
    /// The site's stage.
    public let stage: Stage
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
