import Foundation
import Skerry
import SkerryContent

/// A page of the documentation: a file in Content/docs/.
struct Guide: Decodable, Sendable {
    let title: String
    /// What the page's `<title>` says: more than the sidebar has room for.
    let searchTitle: String
    let published: Date
    /// Change it with the text; it is the sitemap's `lastmod`.
    let updated: Date
    let description: String
    let group: GuideGroup
    /// Its place in the group.
    let order: Int
}

enum GuideGroup: String, Decodable, CaseIterable, Sendable {
    case start, pages, server, ship

    var title: String {
        switch self {
        case .start: "Start here"
        case .pages: "Pages"
        case .server: "With a server"
        case .ship: "Publish"
        }
    }
}

let guides = Collection<Guide>(loader: .files("docs/*.md", in: .module))

/// In reading order.
func orderedGuides() async throws -> [Entry<Guide>] {
    let all = try await guides.entries()
    return GuideGroup.allCases.flatMap { group in
        all.filter { $0.group == group }.sorted { $0.order < $1.order }
    }
}

extension Entry<Guide> {
    /// The introduction is at /docs/ itself.
    static var introduction: String { "index" }
    var route: Route { id == Self.introduction ? .docs : .guide(slug: id) }
}

struct DocsPage: PrerenderedPage {
    let guide: Entry<Guide>
    let all: [Entry<Guide>]

    var meta: PageMeta {
        PageMeta(
            title: guide.searchTitle, description: guide.description,
            schema: .article(headline: guide.searchTitle, published: guide.published, modified: guide.updated, style: .article),
            image: socialCard
        )
        .breadcrumbs()
        .breadcrumbTitle(guide.route == .docs ? "Docs" : guide.title)
    }

    var content: some HTML {
        div(.class("container docs")) {
            GuideList(guides: all)
            Article(.class("guide prose")) {
                div(.class("guide-head")) {
                    Breadcrumbs()
                    Heading(guide.title)
                    p(.class("lede")) { guide.description }
                }
                if sections.count > 1 {
                    Nav(label: "On this page") {
                        p(.class("nav-title")) { "On this page" }
                        ul {
                            for heading in sections {
                                li { Link(to: guide.route, fragment: Fragment(heading.id)) { heading.text } }
                            }
                        }
                    }
                    .attributes(.class("on-this-page"))
                }
                div(.class("guide-body")) {
                    guide.body
                    footer(.class("guide-foot")) {
                        Nav(label: "Previous and next") {
                            if let previous { Neighbor(guide: previous, label: "Previous") }
                            if let next { Neighbor(guide: next, label: "Next") }
                        }
                        .attributes(.class("prev-next"))
                        p(.class("small")) {
                            ExternalLink("\(githubURL)/edit/main/landing-page/Sources/LandingPage/Content/docs/\(guide.id).md") { "Edit this page on GitHub" }
                        }
                    }
                }
            }
        }
    }

    var sections: [Markdown.Heading] { guide.body.headings.filter { $0.depth == 1 } }
    var place: Int { all.firstIndex { $0.id == guide.id }! }
    var previous: Entry<Guide>? { place > 0 ? all[place - 1] : nil }
    var next: Entry<Guide>? { place + 1 < all.count ? all[place + 1] : nil }

    static func routes(in site: Site<Route>) async throws -> [Route] {
        try await guides.entries().map(\.route)
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> DocsPage {
        let all = try await orderedGuides()
        guard let guide = all.first(where: { $0.route == route }) else { throw PageError.notFound }
        return DocsPage(guide: guide, all: all)
    }
}

/// The sidebar. On a narrow screen it is closed until someone opens it.
struct GuideList: HTML {
    let guides: [Entry<Guide>]

    var body: some HTML {
        Nav(label: "Documentation") {
            details {
                summary { "All pages" }
                for group in GuideGroup.allCases {
                    p(.class("nav-title")) { group.title }
                    ul {
                        for guide in guides where guide.group == group {
                            li { Link(to: guide.route) { guide.title } }
                        }
                    }
                }
            }
        }
        .attributes(.class("guide-list"))
    }
}

struct Neighbor: HTML {
    let guide: Entry<Guide>
    let label: String

    var body: some HTML {
        Link(to: guide.route) {
            span(.class("small muted")) { label }
            span { guide.title }
        }
        .attributes(.class("neighbor"))
    }
}
