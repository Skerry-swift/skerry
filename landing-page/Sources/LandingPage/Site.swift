import SwiftAstro

let githubURL = "https://github.com/Skerry-swift/swift-astro"

func makeSite(url: String) -> Site<Route> {
    Site(
        name: "swift-astro",
        url: url,
        description: "A full-stack Swift web framework modeled on Astro: HTML-first, zero JavaScript by default, typed end to end.",
        language: "en",
        publisher: .organization(
            name: "swift-astro",
            logo: url + PublicAsset.ogImagePng.href,
            sameAs: [githubURL]
        ),
        pages: [HomePage.self, DocsPage.self, AboutPage.self, PrivacyPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .docs: DocsPage.self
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
        stage: .fromEnvironment()
    )
}

/// The Open Graph card every page shares until per-page cards exist.
let socialCard = SocialImage(.ogImagePng, alt: "swift-astro: HTML-first websites, typed end to end in Swift.", width: 1200, height: 630)
