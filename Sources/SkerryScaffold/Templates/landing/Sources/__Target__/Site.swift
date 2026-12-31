import Skerry

/// The site's name, shown in the header, footer, titles and text.
let siteName = "{{SiteName}}"

/// The site: its name and address, and which page renders each route in routes.manifest.
func makeSite(url: String) -> Site<Route> {
    Site(
        name: siteName,
        url: url,
        description: "\(siteName) helps you do the one thing it does, quickly and privately.",
        language: "en",
        publisher: .organization(name: siteName),
        pages: [HomePage.self, PrivacyPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .privacy: PrivacyPage.self
            }
        },
        layout: SiteChrome(),
        notFound: NotFoundPage(),
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
        // SKERRY_STAGE=development keeps search engines out of a staging copy.
        stage: .fromEnvironment()
    )
}
