import SampleShared
import Skerry
import SkerryActions
import SkerryLive
import SkerryAssets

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
    /// Signs sessions and forms; a production server needs it.
    public let sessionKey: Secret?
    /// Lets a program subscribe people with JSON; without it there is no API.
    public let apiKey: Secret?
    /// Signs the editor in; without it nobody can.
    public let editorPassword: Secret?

    public init(from env: EnvReader) throws {
        stage = try env.stage()
        siteURL = try env.url("SITE_URL", default: "https://fieldnotes.example")
        newsletterKey = try env.optionalSecret("NEWSLETTER_API_KEY")
        sessionKey = try env.optionalSecret("SESSION_KEY")
        apiKey = try env.optionalSecret("API_KEY")
        editorPassword = try env.optionalSecret("EDITOR_PASSWORD")
    }
}

/// The sample site, configured from `SampleEnv`.
public func makeSampleSite(env: SampleEnv) -> Site<Route> {
    var site = makeSampleSite(stage: env.stage, url: env.siteURL)
    site.sessionKey = env.sessionKey
    Editor.shared.password.withLock { $0 = env.editorPassword }
    if let key = env.apiKey { site.actionsAPI = ActionsAPI(keys: ["sample-app": key]) }
    return site
}

/// The sample site's configuration.
public func makeSampleSite(stage: Stage = .fromEnvironment(), url: String = "https://fieldnotes.example") -> Site<Route> {
    var site = Site(
        name: "Field Notes",
        url: url,
        description: "Notes on building a zero-JavaScript Swift web framework.",
        language: "en-US",
        publisher: .person(author),
        pages: [HomePage.self, PostPage.self, AboutPage.self, SearchPage.self, SubscribePage.self, ThanksPage.self, ReadersPage.self, SignInPage.self, AccountPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .about: AboutPage.self
            case .post: PostPage.self
            case .search: SearchPage.self
            case .subscribe: SubscribePage.self
            case .thanks: ThanksPage.self
            case .readers: ReadersPage.self
            case .signIn: SignInPage.self
            case .account: AccountPage.self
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
    site.actions = [subscribe, signIn, signOut, setPhoto]
    site.live = LiveUpdates()
    site.middleware = [findUser]
    site.requirements = { route in
        switch route {
        case .account: [.signedIn]
        default: []
        }
    }
    site.signIn = { _ in .signIn }
    return site
}
