import SampleShared
import SwiftAstro

let author = Person(
    name: "Ada Example",
    url: "/about/",
    jobTitle: "Swift and the web",
    description: "Writes Field Notes.",
    sameAs: ["https://github.com/example"]
)

/// The sample site's configuration.
public func makeSampleSite(stage: Stage = .fromEnvironment()) -> Site<Route> {
    Site(
        name: "Field Notes",
        url: "https://fieldnotes.example",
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
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
        robots: Robots.allowAll
            .disallow(.search(query: nil))
            .blockAICrawlers([.gptBot, .claudeBot, .googleExtended, .ccBot]),
        stage: stage
    )
}
