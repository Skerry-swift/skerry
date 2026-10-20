import BlogShared
import SwiftAstro

struct BlogLayout: SiteLayout {
    var pageHeader: some HTML {
        header(.class("site-header")) {
            Link(to: .home) { "Field Notes" }
                .attributes(.class("site-title"))
            Nav(label: "Main") {
                ul {
                    li { Link(to: .home) { "Posts" } }
                }
            }
        }
    }

    var pageFooter: some HTML {
        footer(.class("site-footer")) {
            p { "© 2026 Ada Example" }
        }
    }
}

/// The 50 newest posts.
struct HomePage: PrerenderedPage {
    let posts: [Post]

    var meta: PageMeta {
        PageMeta(
            title: "Field Notes",
            description: "A 5,000-post benchmark blog.",
            schema: .collection(posts.map { CollectionItem(.post(slug: $0.slug), name: $0.title) })
        )
    }

    var content: some HTML {
        Heading("Field Notes")
        p { "A 5,000-post benchmark blog." }
        Section(.class("posts")) {
            Heading("Latest posts")
            for post in posts {
                Article(.class("post-summary")) {
                    Heading { Link(to: .post(slug: post.slug)) { post.title } }
                    p { post.summary }
                    p(.class("meta")) { Time(post.date) }
                }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage {
        HomePage(posts: Array(PostLoader.all.prefix(50)))
    }
}

struct PostPage: PrerenderedPage {
    let post: Post

    var meta: PageMeta {
        PageMeta(
            title: post.title,
            description: post.summary,
            canonical: .post(slug: post.slug),
            schema: .article(headline: post.title, published: post.date)
        )
    }

    var content: some HTML {
        Article {
            Heading(post.title)
            p(.class("meta")) {
                "Published "
                Time(post.date)
            }
            ul(.class("tags")) {
                for tag in post.tags { li { tag } }
            }
            RawHTML(unsafe: post.html)
            footer {
                p { Link(to: .home) { "All posts" } }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] {
        PostLoader.all.map { .post(slug: $0.slug) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) throws -> PostPage {
        guard case .post(let slug) = route, let post = PostLoader.bySlug[slug] else { throw PageError.notFound }
        return PostPage(post: post)
    }
}

struct NotFoundPage: PageContent {
    var meta: PageMeta {
        .status(title: "Page not found", description: "There is no page at this address.")
    }

    var content: some HTML {
        Heading("Page not found")
        p { Link(to: .home) { "Go to the home page" } }
    }
}
