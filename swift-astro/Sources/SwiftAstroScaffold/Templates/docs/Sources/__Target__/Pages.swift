import SwiftAstro

struct HomePage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(
            title: "{{SiteName}} documentation",
            description: "Documentation for {{SiteName}}: install it, learn the basics, look things up."
        )
        .breadcrumbTitle("Docs")
    }

    var content: some HTML {
        Stack(.vertical, spacing: 24) {
            Heading("{{SiteName}} documentation")
            p(.class("lede")) { "Start with the first topic, or pick one below." }
            Grid(columns: .adaptive(minimum: .rem(15)), spacing: 16) {
                for topic in Topic.all {
                    Article(.class("card")) {
                        Heading { Link(to: .topic(slug: topic.slug)) { topic.title } }
                        p { topic.summary }
                    }
                }
            }
        }
        .frame(maxWidth: .rem(72))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage { HomePage() }
}

struct TopicPage: PrerenderedPage {
    let topic: Topic

    var meta: PageMeta {
        PageMeta(title: topic.title, description: topic.summary)
            .breadcrumbs()
    }

    var content: some HTML {
        // The sidebar sits beside the text on wide screens and above it below 48rem.
        Stack(.horizontal, spacing: 32) {
            Sidebar()
            Article(.class("prose")) {
                Breadcrumbs()
                Heading(topic.title)
                for paragraph in topic.paragraphs {
                    p { paragraph }
                }
                for part in topic.parts {
                    Section {
                        Heading(part.heading)
                        for paragraph in part.paragraphs {
                            p { paragraph }
                        }
                    }
                }
                if let next = nextTopic {
                    footer {
                        p {
                            "Next: "
                            Link(to: .topic(slug: next.slug)) { next.title }
                        }
                    }
                }
            }
            .frame(maxWidth: .fill)
        }
        .collapse(below: .rem(48))
        .frame(maxWidth: .rem(72))
        .padding(.all, .rem(2))
    }

    var nextTopic: Topic? {
        guard let index = Topic.all.firstIndex(where: { $0.slug == topic.slug }), index + 1 < Topic.all.count else { return nil }
        return Topic.all[index + 1]
    }

    /// One page per topic.
    static func routes(in site: Site<Route>) -> [Route] {
        Topic.all.map { .topic(slug: $0.slug) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) throws -> TopicPage {
        guard case .topic(let slug) = route, let topic = Topic.find(slug) else { throw PageError.notFound }
        return TopicPage(topic: topic)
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
