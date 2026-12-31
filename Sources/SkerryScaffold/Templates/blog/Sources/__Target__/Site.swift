import Skerry

/// Who writes the blog. Used for the about page and in each post's structured data.
let author = Person(
    name: "Ada Example",
    url: "/about/",
    jobTitle: "Writer",
    description: "Writes \(siteName)."
)

/// The site's name, shown in the header, footer, titles and text.
let siteName = "{{SiteName}}"

/// The site: its name and address, and which page renders each route in routes.manifest.
func makeSite(url: String) -> Site<Route> {
    Site(
        name: siteName,
        url: url,
        description: "Notes and essays by \(author.name).",
        language: "en",
        publisher: .person(author),
        pages: [HomePage.self, PostPage.self, TagPage.self, AboutPage.self],
        page: { route in
            switch route {
            case .home: HomePage.self
            case .post: PostPage.self
            case .tag: TagPage.self
            case .about: AboutPage.self
            }
        },
        layout: SiteChrome(),
        notFound: NotFoundPage(),
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
        generatedFiles: [feed],
        // SKERRY_STAGE=development keeps search engines out of a staging copy.
        stage: .fromEnvironment()
    )
}
