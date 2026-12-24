import Skerry
import SkerryContent

struct HomePage: PrerenderedPage {
    let posts: [Entry<Post>]

    var meta: PageMeta {
        PageMeta(
            title: "{{SiteName}}",
            description: "Notes and essays by \(author.name).",
            schema: .collection(posts.map { CollectionItem(.post(slug: $0.id), name: $0.title) })
        )
        .breadcrumbTitle("Home")
    }

    var content: some HTML {
        Stack(.vertical, spacing: 24) {
            Heading("{{SiteName}}")
            p(.class("lede")) { "Notes and essays by \(author.name)." }
            for post in posts {
                Article(.class("post-card")) {
                    Heading { Link(to: .post(slug: post.id)) { post.title } }
                    p(.class("muted")) { Time(post.date) }
                    p { post.summary }
                }
            }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> HomePage {
        HomePage(posts: try await newestPosts())
    }
}

struct PostPage: PrerenderedPage {
    let post: Entry<Post>

    var meta: PageMeta {
        PageMeta(
            title: post.title,
            description: post.summary,
            schema: .article(headline: post.title, published: post.date, author: author)
        )
        .breadcrumbs()
    }

    var content: some HTML {
        Article(.class("prose")) {
            Breadcrumbs()
            Heading(post.title)
            p(.class("muted")) {
                "Published "
                Time(post.date)
            }
            post.body
            footer {
                p { Link(to: .home) { "All posts" } }
            }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    /// One page per post.
    static func routes(in site: Site<Route>) async throws -> [Route] {
        try await posts.entries().map { .post(slug: $0.id) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> PostPage {
        guard case .post(let slug) = route else { throw PageError.notFound }
        return PostPage(post: try await posts.entry(slug))
    }
}

struct AboutPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "About", description: "Who writes {{SiteName}}.", schema: .profile(author))
            .breadcrumbs()
    }

    var content: some HTML {
        Article(.class("prose")) {
            Breadcrumbs()
            Heading("About")
            p { "\(author.name) writes {{SiteName}}. Say who you are and what you write about here." }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.about] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> AboutPage { AboutPage() }
}

struct NotFoundPage: PageContent {
    var meta: PageMeta {
        .status(title: "Page not found", description: "There is no page at this address.")
    }

    var content: some HTML {
        Stack(.vertical, spacing: 16) {
            Heading("Page not found")
            p { "There is no page at this address. It may have moved, or the link may be mistyped." }
            p { Link(to: .home) { "See all posts" } }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }
}
