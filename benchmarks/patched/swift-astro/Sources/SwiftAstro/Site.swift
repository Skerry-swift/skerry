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

    /// Reads `SWIFT_ASTRO_STAGE` (`production`, `staging`, `development`). An unknown value
    /// stops the process, so a typo cannot ship a staging site as production.
    public static func fromEnvironment(default fallback: Stage = .production) -> Stage {
        guard let raw = ProcessInfo.processInfo.environment["SWIFT_ASTRO_STAGE"] else { return fallback }
        guard let stage = Stage(rawValue: raw) else { fatalError("SWIFT_ASTRO_STAGE must be production, staging or development, got \(raw)") }
        return stage
    }
}

/// Site-wide configuration: identity, pages, layout, robots and security policy.
public struct Site<Route: Routable>: Sendable {
    public var name: String
    /// Absolute origin such as `https://example.com`, without a trailing slash.
    public let baseURL: String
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
    public var stylesheets: [PublicAsset]
    public var favicon: PublicAsset?
    /// Every file from `Public/`, served and copied to `dist/_astro/`.
    public var assets: [PublicAsset]
    public var robots: Robots<Route>
    public var security: SecurityPolicy
    public var budgets: Budgets<Route>
    public var stage: Stage
    /// Text of the skip link `Page` puts first in `<body>`.
    public var skipLinkText: String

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
        stylesheets: [PublicAsset] = [],
        favicon: PublicAsset? = nil,
        assets: [PublicAsset] = [],
        robots: Robots<Route> = .allowAll,
        security: SecurityPolicy = .strict,
        budgets: Budgets<Route> = .standard,
        stage: Stage = .production,
        skipLinkText: String = "Skip to content"
    ) {
        precondition(url.hasPrefix("https://") || url.hasPrefix("http://"), "Site url must be absolute, got \(url)")
        self.name = name
        self.baseURL = url.hasSuffix("/") ? String(url.dropLast()) : url
        self.description = description
        self.language = language
        self.publisher = publisher
        self.pages = pages
        self.page = page
        self.layout = layout
        self.notFound = notFound
        self.stylesheets = stylesheets
        self.favicon = favicon
        self.assets = Array(Set(assets + stylesheets + (favicon.map { [$0] } ?? []))).sorted { $0.source < $1.source }
        self.robots = robots
        self.security = security
        self.budgets = budgets
        self.stage = stage
        self.skipLinkText = skipLinkText
    }

    /// Absolute URL of a route.
    public func url(for route: Route) -> String {
        baseURL + route.path
    }
}

// MARK: - Robots

/// robots.txt rules keyed by route, so renaming a route updates its rule.
public struct Robots<Route: Routable>: Sendable {
    public enum Crawler: String, Sendable, CaseIterable {
        // User-agent tokens the framework maintains in one place.
        case gptBot = "GPTBot"
        case chatGPTUser = "ChatGPT-User"
        case claudeBot = "ClaudeBot"
        case googleExtended = "Google-Extended"
        case applebotExtended = "Applebot-Extended"
        case ccBot = "CCBot"
        case perplexityBot = "PerplexityBot"
        case bytespider = "Bytespider"
        case metaExternalAgent = "meta-externalagent"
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

    /// Blocks AI training and answer crawlers from the whole site.
    public func blockAICrawlers(_ crawlers: [Crawler] = Crawler.allCases) -> Self {
        var copy = self
        copy.rules += crawlers.map { Rule(userAgent: $0.rawValue, disallow: ["/"]) }
        return copy
    }

    /// True when the `*` group disallows the path, so crawlers never see the page's `noindex`.
    func blocksAllCrawlers(_ path: String) -> Bool {
        rules.filter { $0.userAgent == "*" }.flatMap(\.disallow).contains { path.hasPrefix($0) }
    }

    func render(sitemapURL: String, stage: Stage) -> String {
        guard stage == .production else {
            return "# \(stage.rawValue): nothing here should be indexed\nUser-agent: *\nDisallow: /\n"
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
                out += "Disallow:\n"
            } else {
                for path in paths { out += "Disallow: \(path)\n" }
            }
            out += "\n"
        }
        out += "Sitemap: \(sitemapURL)\n"
        return out
    }
}
