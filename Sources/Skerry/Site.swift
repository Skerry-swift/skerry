import Foundation

/// The header and footer every page shares. Pages supply what goes inside `<main>`.
public protocol SiteLayout: Sendable {
    associatedtype Header: HTML
    associatedtype Footer: HTML

    /// Goes before `<main>`; usually a `header` with the site title and a `Nav`.
    @HTMLBuilder var pageHeader: Header { get }
    /// Goes after `<main>`; usually a `footer`.
    @HTMLBuilder var pageFooter: Footer { get }
}

/// Where the site is running. Outside production, robots.txt disallows everything, every
/// response carries `X-Robots-Tag: noindex`, and HSTS is not sent.
public enum Stage: String, Sendable {
    case production
    case staging
    case development

    /// Reads `SKERRY_STAGE` (`production`, `staging`, `development`). An unknown value
    /// stops the process, so a typo cannot ship a staging site as production.
    public static func fromEnvironment(default fallback: Stage = .production) -> Stage {
        guard let raw = ProcessInfo.processInfo.environment["SKERRY_STAGE"] else { return fallback }
        guard let stage = Stage(rawValue: raw) else { fatalError("SKERRY_STAGE must be production, staging or development, got \(raw)") }
        return stage
    }
}

/// Site-wide configuration: identity, pages, layout, robots and security policy.
public struct Site<Route: Routable>: Sendable {
    public var name: String
    /// Absolute URL of the site's root without a trailing slash: an origin such as
    /// `https://example.com`, or an origin and a path, `https://user.github.io/repo`, for a
    /// site hosted under a path.
    public let baseURL: String
    /// The path part of `baseURL`: empty at the root of an origin, `/repo` under a path.
    /// Route paths, asset `href`s and redirect paths stay relative to the site's root (and
    /// files in the output keep those paths); the framework adds this prefix wherever it
    /// writes one into a page, a response header or a host rule file. See ``href(_:)``.
    public let basePath: String
    public var description: String?
    /// BCP 47 language for `<html lang>`, dates and `inLanguage`.
    public var language: String
    public var publisher: Publisher
    /// Every page type, so the static build can ask each for its routes.
    public var pages: [any Page<Route>.Type]
    /// Which page renders a route. Write it as an exhaustive `switch` so a new route case
    /// cannot be forgotten.
    public var page: @Sendable (Route) -> any Page<Route>.Type
    public var layout: any SiteLayout
    public var notFound: any PageContent<Route>
    /// Rendered with status 500 when a page fails on the server, and written to `500.html`.
    public var error: any PageContent<Route>
    public var stylesheets: [PublicAsset]
    public var favicon: PublicAsset?
    /// Every file from `Public/`, served and copied to `dist/_skerry/`.
    public var assets: [PublicAsset]
    /// `Public/` files also served at a path of their own, such as `/ads.txt`; see ``FixedFile``.
    public var fixedFiles: [FixedFile]
    /// Feature modules plugged into the site, such as `SkerryAssets`; see ``SiteExtension``.
    public var extensions: [any SiteExtension] = []
    public var robots: Robots<Route>
    /// Hand-written redirects from paths no route owns; see ``SiteRedirect``. Renamed and
    /// removed routes belong in the route enum's `history` instead.
    public var redirects: [SiteRedirect<Route>]
    /// Text files generated at fixed paths, such as feeds; see ``GeneratedFile``.
    public var generatedFiles: [GeneratedFile<Route>]
    public var security: SecurityPolicy
    public var budgets: Budgets<Route>
    public var staticHeaders: StaticHeaders
    /// Pages the browser should fetch or render ahead; none by default. See ``Speculation``.
    public var speculation: Speculation<Route>?
    /// Fades from one page to the next in browsers with cross-document view transitions,
    /// unless the reader asks for less motion. `.transitionName(_:)` carries an element over.
    public var viewTransitions = false
    /// Set by ``processStylesheets(with:)``, for the styles pages generate.
    var cssTool: LightningCSS?
    /// When the server may reuse on-demand pages that don't call `context.cache.set`, by route.
    public var cacheRules: @Sendable (Route) -> CacheRule? = { _ in nil }
    /// Where reused pages are kept; this process's memory by default.
    public var cacheProvider: any RouteCacheProvider = MemoryRouteCache()
    /// Runs before on-demand pages, form posts and JSON calls; see ``Middleware``.
    public var middleware: [Middleware<Route>] = []
    /// What a visitor must be to open a route or post to a form on it; see ``Requirement``.
    /// Only on-demand routes can have any, and the build checks that. An action that JSON
    /// calls can reach needs its own `requires:`, since such a call has no route.
    public var requirements: @Sendable (Route) -> [Requirement] = { _ in [] }
    /// Where a visitor goes who has to sign in for a route, instead of a plain 401.
    public var signIn: (@Sendable (_ wanted: Route) -> Route)?
    public var stage: Stage
    /// Text of the skip link `Page` puts first in `<body>`.
    public var skipLinkText: String
    /// How page titles become `<title>`: `%s` is the page's title. Defaults to
    /// `%s · <site name>`; a page titled with the site's name, or marked
    /// ``PageMeta/exactTitle()``, is used as it is.
    public var titleTemplate: String
    /// `<meta>` tags on every page, such as `.themeColor("#f05138")`.
    public var meta: [HeadMeta]

    public init(
        name: String,
        url: String,
        description: String? = nil,
        language: String = "en",
        publisher: Publisher,
        pages: [any Page<Route>.Type],
        page: @escaping @Sendable (Route) -> any Page<Route>.Type,
        layout: any SiteLayout,
        notFound: any PageContent<Route>,
        error: (any PageContent<Route>)? = nil,
        stylesheets: [PublicAsset] = [],
        favicon: PublicAsset? = nil,
        assets: [PublicAsset] = [],
        fixedFiles: [FixedFile] = [],
        robots: Robots<Route> = .allowAll,
        redirects: [SiteRedirect<Route>] = [],
        generatedFiles: [GeneratedFile<Route>] = [],
        security: SecurityPolicy = .strict,
        budgets: Budgets<Route> = .standard,
        staticHeaders: StaticHeaders = .headersFile,
        stage: Stage = .production,
        skipLinkText: String = "Skip to content",
        titleTemplate: String? = nil,
        meta: [HeadMeta] = []
    ) {
        precondition(url.hasPrefix("https://") || url.hasPrefix("http://"), "Site url must be absolute, got \(url)")
        self.name = name
        self.baseURL = url.hasSuffix("/") ? String(url.dropLast()) : url
        let afterScheme = baseURL[baseURL.range(of: "://")!.upperBound...]
        self.basePath = afterScheme.firstIndex(of: "/").map { String(afterScheme[$0...]) } ?? ""
        precondition(!basePath.contains("?") && !basePath.contains("#") && !basePath.contains("//"), "Site url must be an origin with an optional path, got \(url)")
        self.description = description
        self.language = language
        self.publisher = publisher
        self.pages = pages
        self.page = page
        self.layout = layout
        self.notFound = notFound
        self.error = error ?? DefaultErrorPage<Route>()
        self.stylesheets = stylesheets
        self.favicon = favicon
        self.assets = Array(Set(assets + stylesheets + (favicon.map { [$0] } ?? []))).sorted { $0.source < $1.source }
        self.fixedFiles = fixedFiles
        self.robots = robots
        self.redirects = redirects
        self.generatedFiles = generatedFiles
        self.security = security
        self.budgets = budgets
        self.staticHeaders = staticHeaders
        self.stage = stage
        self.skipLinkText = skipLinkText
        let template = titleTemplate ?? "%s · " + name
        precondition(template.components(separatedBy: "%s").count == 2, "Site titleTemplate must contain %s exactly once, got \(template)")
        self.titleTemplate = template
        self.meta = meta
    }

    /// The `<title>` for a page.
    func documentTitle(_ meta: PageMeta<Route>) -> String {
        guard meta.usesTitleTemplate, meta.title != name else { return meta.title }
        return titleTemplate.replacingOccurrences(of: "%s", with: meta.title)
    }

    /// How a route is produced. The page type that renders it is the only declaration:
    /// a route is on demand when `page(route)` is an `OnDemandPage`, and prerendered
    /// otherwise. A page that conforms to `Page` alone fails `planRoutes`.
    public func rendering(of route: Route) -> Rendering {
        page(route) is any OnDemandPage<Route>.Type ? .onDemand : .prerender
    }

    /// Absolute URL of a route.
    public func url(for route: Route) -> String {
        baseURL + route.path
    }

    /// The URL path a browser requests for a path relative to the site's root, such as a
    /// route's `path` or an asset's `href`: `/repo/blog/` for `/blog/` under `/repo`.
    public func href(_ path: String) -> String {
        basePath + path
    }
}

// MARK: - Robots

/// robots.txt rules keyed by route, so renaming a route updates its rule.
public struct Robots<Route: Routable>: Sendable {
    /// AI user-agent tokens the framework maintains in one place, grouped by what the
    /// crawler does (checked against the vendors' documentation).
    public enum Crawler: String, Sendable, CaseIterable {
        // Training: collect content for model training.
        case gptBot = "GPTBot"
        case claudeBot = "ClaudeBot"
        case googleExtended = "Google-Extended"
        case applebotExtended = "Applebot-Extended"
        case ccBot = "CCBot"
        case metaExternalAgent = "meta-externalagent"
        // AI search: index pages for an AI search product. Blocking removes the site from it.
        case oaiSearchBot = "OAI-SearchBot"
        case claudeSearchBot = "Claude-SearchBot"
        case perplexityBot = "PerplexityBot"
        case metaWebIndexer = "meta-webindexer"
        // User-initiated: fetch a page because a person asked. These may ignore robots.txt.
        case chatGPTUser = "ChatGPT-User"
        case claudeUser = "Claude-User"
        case perplexityUser = "Perplexity-User"
        case metaExternalFetcher = "meta-externalfetcher"

        public enum Purpose: Sendable, CaseIterable {
            case training
            case search
            /// Fetches on a person's request; vendors say robots.txt may not apply.
            case userInitiated
        }

        public var purpose: Purpose {
            switch self {
            case .gptBot, .claudeBot, .googleExtended, .applebotExtended, .ccBot, .metaExternalAgent: .training
            case .oaiSearchBot, .claudeSearchBot, .perplexityBot, .metaWebIndexer: .search
            case .chatGPTUser, .claudeUser, .perplexityUser, .metaExternalFetcher: .userInitiated
            }
        }
    }

    struct Rule: Sendable {
        var userAgent: String
        var disallow: [String]
    }

    var rules: [Rule] = []

    public static var allowAll: Self { Robots() }

    /// Disallows a route and everything below it for all crawlers.
    public func disallow(_ routes: Route...) -> Self {
        var copy = self
        copy.rules.append(Rule(userAgent: "*", disallow: routes.map(\.path)))
        return copy
    }

    /// Blocks AI crawlers by purpose from the whole site: training only by default,
    /// `.blockAICrawlers(.training, .search)` to leave AI search products too. Blocking
    /// `.userInitiated` fetchers is a request, not a guarantee.
    public func blockAICrawlers(_ purposes: Crawler.Purpose...) -> Self {
        let wanted = purposes.isEmpty ? [.training] : purposes
        return blockAICrawlers(Crawler.allCases.filter { wanted.contains($0.purpose) })
    }

    /// Blocks the named AI crawlers from the whole site.
    public func blockAICrawlers(_ crawlers: [Crawler]) -> Self {
        var copy = self
        copy.rules += crawlers.map { Rule(userAgent: $0.rawValue, disallow: ["/"]) }
        return copy
    }

    /// True when the `*` group disallows the path, so crawlers never see the page's `noindex`.
    func blocksAllCrawlers(_ path: String) -> Bool {
        rules.filter { $0.userAgent == "*" }.flatMap(\.disallow).contains { path.hasPrefix($0) }
    }

    /// `basePath` prefixes each rule. robots.txt only takes effect at the root of an
    /// origin, so a site under a path gets a file to merge into the origin's own.
    func render(sitemapURL: String, basePath: String = "", stage: Stage) -> String {
        // Outside production crawling stays allowed, so crawlers can fetch pages and see the
        // `X-Robots-Tag: noindex` every response carries. A `Disallow: /` would hide that
        // header, and a linked staging URL could still be indexed.
        guard stage == .production else {
            return "# \(stage.rawValue): every response is sent with X-Robots-Tag: noindex, so crawling is allowed.\n# Put non-production sites behind authentication as well.\nUser-agent: *\nAllow: /\n"
        }
        var groups: [(String, [String])] = []
        for rule in rules {
            if let index = groups.firstIndex(where: { $0.0 == rule.userAgent }) {
                groups[index].1 += rule.disallow
            } else {
                groups.append((rule.userAgent, rule.disallow))
            }
        }
        // The `*` group goes last so named crawlers read their own rules first.
        groups.sort { ($0.0 == "*" ? 1 : 0) < ($1.0 == "*" ? 1 : 0) }
        if !groups.contains(where: { $0.0 == "*" }) { groups.append(("*", [])) }
        var out = ""
        for (agent, paths) in groups {
            out += "User-agent: \(agent)\n"
            if paths.isEmpty {
                out += "Allow: /\n"
            } else {
                for path in paths { out += "Disallow: \(basePath + path)\n" }
            }
            out += "\n"
        }
        out += "Sitemap: \(sitemapURL)\n"
        return out
    }
}

/// The error page when a site gives none: no details, ever.
public struct DefaultErrorPage<Route: Routable>: PageContent {
    public init() {}

    public var meta: PageMeta<Route> {
        .status(title: "Something went wrong", description: "The page could not be shown.")
    }

    public var content: some HTML {
        Heading("Something went wrong")
        p { "The page could not be shown. Please try again later." }
    }
}
