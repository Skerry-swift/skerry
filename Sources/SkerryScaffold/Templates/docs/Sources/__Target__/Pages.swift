import Skerry
import SkerryContent

struct HomePage: PrerenderedPage {
    let guides: [Entry<Guide>]

    var meta: PageMeta {
        PageMeta(
            title: "\(siteName) documentation",
            description: "Documentation for \(siteName): install it, learn the basics, look things up."
        )
        .breadcrumbTitle("Docs")
    }

    var content: some HTML {
        Stack(.vertical, spacing: 24) {
            Heading("\(siteName) documentation")
            p(.class("lede")) { "Start with the first page, or pick one below." }
            Grid(columns: .adaptive(minimum: .rem(15)), spacing: 16) {
                for guide in guides {
                    Article(.class("card")) {
                        Heading { Link(to: .topic(slug: guide.id)) { guide.title } }
                        p { guide.description }
                    }
                }
            }
        }
        .frame(maxWidth: .rem(72))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> HomePage {
        HomePage(guides: try await orderedGuides())
    }
}

struct TopicPage: PrerenderedPage {
    let guide: Entry<Guide>
    let all: [Entry<Guide>]

    var meta: PageMeta {
        PageMeta(title: guide.title, description: guide.description, lastModified: guide.updated)
            .breadcrumbs()
    }

    var content: some HTML {
        // Three columns on a wide screen, one on a narrow one; styles.css decides.
        div(.class("docs")) {
            // Both lists are in the page, and the stylesheet shows the one that fits.
            div(.class("side-wide")) { GuideList(guides: all) }
            div(.class("side-narrow")) {
                details {
                    summary { "All pages" }
                    GuideList(guides: all)
                }
            }
            if sections.count > 1 {
                div(.class("toc")) {
                    Nav(label: "On this page") {
                        p(.class("nav-title")) { "On this page" }
                        ul {
                            for heading in sections {
                                li { Link(to: .topic(slug: guide.id), fragment: Fragment(heading.id)) { heading.text } }
                            }
                        }
                    }
                }
            }
            Article(.class("prose")) {
                Breadcrumbs()
                Heading(guide.title)
                p(.class("lede")) { guide.description }
                guide.body
                footer(.class("guide-foot")) {
                    p(.class("muted")) {
                        "Last updated "
                        Time(guide.updated)
                    }
                    if previous != nil || next != nil {
                        Nav(label: "Previous and next") {
                            ul(.class("prev-next")) {
                                if let previous { li { Neighbor(guide: previous, label: "Previous") } }
                                if let next { li(.class("next")) { Neighbor(guide: next, label: "Next") } }
                            }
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

    /// One page per Markdown file.
    static func routes(in site: Site<Route>) async throws -> [Route] {
        try await orderedGuides().map { .topic(slug: $0.id) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> TopicPage {
        let all = try await orderedGuides()
        guard case .topic(let slug) = route, let guide = all.first(where: { $0.id == slug }) else { throw PageError.notFound }
        return TopicPage(guide: guide, all: all)
    }
}

/// Every page by group, with the current one marked by `aria-current` automatically.
struct GuideList: HTML {
    let guides: [Entry<Guide>]

    var body: some HTML {
        Nav(label: "Documentation") {
            for group in GuideGroup.allCases {
                p(.class("nav-title")) { group.title }
                ul(.class("sidebar")) {
                    for guide in guides where guide.group == group {
                        li { Link(to: .topic(slug: guide.id)) { guide.title } }
                    }
                }
            }
        }
    }
}

struct Neighbor: HTML {
    let guide: Entry<Guide>
    let label: String

    var body: some HTML {
        span(.class("muted")) { label }
        Link(to: .topic(slug: guide.id)) { guide.title }
    }
}

struct NotFoundPage: PageContent {
    var meta: PageMeta {
        .status(title: "Page not found", description: "There is no page at this address.")
    }

    var content: some HTML {
        Stack(.vertical, spacing: 16) {
            Heading("Page not found")
            p { "There is no page at this address. It may have moved, or the link may be mistyped." }
            p { Link(to: .home) { "Go to the documentation home" } }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }
}
