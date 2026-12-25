#if Server && Database && Content
import Foundation
import Skerry
import SkerryActions
import SkerryAssets
import SkerryContent
import SkerryDatabase
import SkerryLive
import SkerryServer

struct AppEnv: EnvConfig {
    let siteURL: String
    let sessionKey: Secret?
    let databaseURL: Secret?
    let appKey: Secret?

    init(from env: EnvReader) throws {
        siteURL = try env.url("SITE_URL", default: "https://example.com")
        sessionKey = try env.optionalSecret("SESSION_KEY")
        databaseURL = try env.optionalSecret("DATABASE_URL")
        appKey = try env.optionalSecret("APP_KEY")
    }
}

func makeSite(url: String) -> Site<Route> {
    Site(
        name: "Harbor Notes",
        url: url,
        description: "Notes from the harbor.",
        language: "en",
        publisher: .person(Person(name: "Ada Example", url: "/about/")),
        pages: [
            HomePage.self, AboutPage.self, PostPage.self, ArchivePage.self, SearchPage.self,
            ContactPage.self, ThanksPage.self, GuestbookPage.self, SignInPage.self, AccountPage.self,
        ],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .about: AboutPage.self
            case .post: PostPage.self
            case .archive: ArchivePage.self
            case .search: SearchPage.self
            case .contact: ContactPage.self
            case .thanks: ThanksPage.self
            case .guestbook: GuestbookPage.self
            case .signIn: SignInPage.self
            case .account: AccountPage.self
            }
        },
        layout: SiteChrome(),
        notFound: NotFoundPage(),
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
        redirects: [
            .temporary("/latest", to: .home),
            .external("/chat", to: "https://chat.example.com/invite"),
        ],
        generatedFiles: [
            .feed(items: { _ in
                try await posts.entries().map {
                    FeedItem(route: .post(slug: $0.id), title: $0.title, summary: $0.summary, published: $0.date)
                }
            }),
        ],
        stage: .fromEnvironment()
    )
}

/// The site with everything that needs a server.
func makeFullSite(env: AppEnv) -> Site<Route> {
    var site = makeSite(url: env.siteURL)
    site.actions = [contact, sign, signIn, signOut, setPhoto]
    site.sessionKey = env.sessionKey
    site.database = Database(url: env.databaseURL, migrations: migrations)
    site.live = LiveUpdates()
    site.middleware = [findUser]
    site.requirements = { route in
        switch route {
        case .account: [.signedIn]
        default: []
        }
    }
    site.signIn = { _ in .signIn }
    site.trustedProxies = 1
    site.markdownImage = { image in
        ImageAsset.all.first { $0.source == image.source }.map { Image($0, alt: image.alt) }
    }
    if let key = env.appKey {
        site.actionsAPI = ActionsAPI(keys: ["ios-app": key])
    }
    return site
}

/// `main.swift` of a site with a server.
func serverMain() async {
    let env = Env.loadOrExit(AppEnv.self)
    var site = makeSite(url: env.siteURL)
    site.sessionKey = env.sessionKey
    exit(await ServerCommand.run(site))
}
#endif
