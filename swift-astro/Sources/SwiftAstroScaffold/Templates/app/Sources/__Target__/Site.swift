import SwiftAstro

/// The site: its name and address, and which page renders each route in routes.manifest.
func makeSite(url: String) -> Site<Route> {
    Site(
        name: AppInfo.name,
        url: url,
        description: AppInfo.tagline,
        language: "en",
        publisher: .organization(name: AppInfo.name),
        pages: [HomePage.self, SupportPage.self, PrivacyPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .support: SupportPage.self
            case .privacy: PrivacyPage.self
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
