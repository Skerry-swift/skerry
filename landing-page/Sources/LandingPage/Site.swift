import Skerry

let githubURL = "https://github.com/Skerry-swift/skerry"
let blogURL = "https://skerry-swift.github.io/blog/"

func makeSite(url: String) -> Site<Route> {
    Site(
        name: "skerry",
        url: url,
        description: "A full-stack Swift web framework modeled on Astro: HTML-first, zero JavaScript by default, typed end to end.",
        language: "en",
        publisher: .organization(
            name: "skerry",
            logo: url + PublicAsset.ogImagePng.href,
            sameAs: [githubURL]
        ),
        pages: [HomePage.self, DocsPage.self, AboutPage.self, PrivacyPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .docs, .guide: DocsPage.self
            case .about: AboutPage.self
            case .privacy: PrivacyPage.self
            }
        },
        layout: LandingLayout(),
        notFound: NotFoundPage(),
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
        robots: .allowAll,
        // GitHub Pages reads no _headers file.
        staticHeaders: .metaFallback,
        stage: .fromEnvironment()
    )
}

/// The Open Graph card every page shares until per-page cards exist.
let socialCard = SocialImage(.ogImagePng, alt: "skerry: HTML-first websites, typed end to end in Swift.", width: 1200, height: 630)
