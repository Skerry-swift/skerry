import BlogShared
import Foundation
import SwiftAstro

// swift run -c release BlogSite build [--out dist]
// BLOG_BUDGETS=off turns budgets off, so the build skips the budget measurement.
let budgetsOff = ProcessInfo.processInfo.environment["BLOG_BUDGETS"] == "off"
let author = Person(name: "Ada Example", url: "/", jobTitle: nil, description: nil, sameAs: [])

let site = Site<Route>(
    name: "Field Notes",
    url: "https://fieldnotes.example",
    description: "A 5,000-post benchmark blog.",
    language: "en-US",
    publisher: .person(author),
    pages: [HomePage.self, PostPage.self],
    page: { route in
        switch route {
        case .home: HomePage.self
        case .post: PostPage.self
        }
    },
    layout: BlogLayout(),
    notFound: NotFoundPage(),
    stylesheets: [.stylesCss],
    favicon: .faviconSvg,
    assets: PublicAsset.all,
    budgets: budgetsOff ? Budgets(default: Budget(severity: .off)) : .standard
)

exit(await SiteCommand.run(site))
