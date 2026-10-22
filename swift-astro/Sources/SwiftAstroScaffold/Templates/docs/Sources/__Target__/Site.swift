import SwiftAstro

/// The site: its name and address, and which page renders each route in routes.manifest.
func makeSite(url: String) -> Site<Route> {
    Site(
        name: "{{SiteName}}",
        url: url,
        description: "Documentation for {{SiteName}}: install it, learn the basics, look things up.",
        language: "en",
        publisher: .organization(name: "{{SiteName}}"),
        pages: [HomePage.self, TopicPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .topic: TopicPage.self
            }
        },
        layout: SiteChrome(),
        notFound: NotFoundPage(),
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
        // SWIFT_ASTRO_STAGE=development keeps search engines out of a staging copy.
        stage: .fromEnvironment()
    )
}
