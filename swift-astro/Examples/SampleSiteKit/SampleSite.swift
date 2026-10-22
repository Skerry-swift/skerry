import SampleShared
import SwiftAstro
import SwiftAstroAssets

let author = Person(
    name: "Ada Example",
    url: "/about/",
    jobTitle: "Swift and the web",
    description: "Writes Field Notes.",
    sameAs: ["https://github.com/example"]
)

extension FontFamily {
    /// Source Serif 4 (SIL Open Font License; see Assets/Fonts/SourceSerif4-LICENSE.md),
    /// served from the site's own files with a metric-matched Times New Roman fallback.
    static let sourceSerif = FontFamily(
        provider: .local([.file(.fontsSourceSerif4Regular), .file(.fontsSourceSerif4Bold)]),
        name: "Source Serif 4", fallbacks: [.serif]
    )
}

/// What the sample reads from the environment at startup.
public struct SampleEnv: EnvConfig {
    public let stage: Stage
    public let siteURL: String
    /// Server-side only; never rendered. Unused by the pages, present to show the type.
    public let newsletterKey: Secret?

    public init(from env: EnvReader) throws {
        stage = try env.stage()
        siteURL = try env.url("SITE_URL", default: "https://fieldnotes.example")
        newsletterKey = try env.optionalSecret("NEWSLETTER_API_KEY")
    }
}

/// The sample site, configured from `SampleEnv`.
public func makeSampleSite(env: SampleEnv) -> Site<Route> {
    makeSampleSite(stage: env.stage, url: env.siteURL)
}

/// The sample site's configuration.
public func makeSampleSite(stage: Stage = .fromEnvironment(), url: String = "https://fieldnotes.example") -> Site<Route> {
    var site = Site(
        name: "Field Notes",
        url: url,
        description: "Notes on building a zero-JavaScript Swift web framework.",
        language: "en-US",
        publisher: .person(author),
        pages: [HomePage.self, PostPage.self, AboutPage.self, SearchPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .about: AboutPage.self
            case .post: PostPage.self
            case .search: SearchPage.self
            }
        },
        layout: SampleLayout(),
        notFound: NotFoundPage(),
        error: ErrorPage(),
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
        robots: Robots.allowAll
            .disallow(.search(query: nil))
            .blockAICrawlers(),  // training crawlers; AI search stays allowed
        stage: stage
    )
    site.fonts = [.sourceSerif]
    return site
}
