import SampleShared
import SwiftAstro

struct HomePage: PrerenderedPage {
    let posts: [Post]

    var meta: PageMeta {
        PageMeta(
            title: "Field Notes",
            description: "Notes on building a zero-JavaScript Swift web framework.",
            schema: .collection(posts.map { CollectionItem(.post(slug: $0.slug), name: $0.title) })
        )
    }

    var content: some HTML {
        Heading("Field Notes")
        p { "Notes on building a web framework where the Swift compiler checks the whole stack." }
        Section(.class("posts")) {
            Heading("Latest posts")
            for post in posts {
                PostSummary(post: post)
            }
        }
        Aside {
            Heading("Topics")
            ul {
                li { Link(to: .search(query: "swift")) { "Posts about Swift" } }
                li { Link(to: .search(query: "security")) { "Posts about security" } }
                li { Link(to: .post(slug: "typed-routes"), fragment: .linkChecking) { "How links are checked" } }
                li { Link(to: .post(slug: "hello-world"), fragment: PostPage.Anchors.discuss) { "Discuss the first post" } }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage {
        HomePage(posts: Post.all)
    }
}

/// A card for one post, reused by the home and search pages.
struct PostSummary: HTML {
    let post: Post

    var body: some HTML {
        Article(.class("post-summary")) {
            Heading { Link(to: .post(slug: post.slug)) { post.title } }
            p { post.summary }
            p(.class("meta")) { Time(post.date) }
        }
    }
}

struct PostPage: PrerenderedPage {
    let post: Post

    /// Headings other pages can link to on every post.
    enum Anchors: String, PageAnchor {
        case discuss
    }

    var meta: PageMeta {
        PageMeta(
            title: post.title,
            description: post.summary,
            canonical: .post(slug: post.slug),
            schema: .article(headline: post.title, published: post.date, modified: post.updated)
        )
    }

    var content: some HTML {
        Article {
            Heading(post.title)
            p(.class("meta")) {
                "Published "
                Time(post.date)
                if let updated = post.updated {
                    " · updated "
                    Time(updated)
                }
            }
            for paragraph in post.body {
                p { paragraph }
            }
            for section in post.sections {
                Section {
                    Heading(section.title, id: section.anchor)
                    for paragraph in section.paragraphs {
                        p { paragraph }
                    }
                }
            }
            Section {
                Heading("Discuss this post", id: Anchors.discuss)
                p { "Questions and corrections are welcome by email." }
            }
            footer {
                p { Link(to: .home) { "All posts" } }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] {
        Post.all.map { .post(slug: $0.slug) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) throws -> PostPage {
        guard case .post(let slug) = route, let post = Post.find(slug) else {
            throw PageError.notFound
        }
        return PostPage(post: post)
    }
}

struct AboutPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "About", description: "Who writes Field Notes.", schema: .profile(author))
    }

    var content: some HTML {
        Article {
            Heading("About")
            p { "\(author.name) writes about \(author.jobTitle ?? "software")." }
            p { ExternalLink("https://github.com/example") { "Code on GitHub" } }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.about] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> AboutPage { AboutPage() }
}

/// Rendered on demand: the results depend on `?q=`.
struct SearchPage: OnDemandPage {
    let query: String?
    let results: [Post]

    var meta: PageMeta {
        PageMeta(
            title: query.map { "Posts matching “\($0)”" } ?? "Search",
            description: "Search results on Field Notes."
        )
    }

    var content: some HTML {
        Heading(query.map { "Posts matching “\($0)”" } ?? "Search")
        if results.isEmpty {
            p { "Nothing matches yet." }
        }
        for post in results {
            PostSummary(post: post)
        }
    }

    // No sitemapRoutes: search URLs stay out of the sitemap, and robots.txt disallows them.

    static func load(_ route: Route, in context: RequestContext<Route>) -> SearchPage {
        // Only on-demand pages see the request; a prefetch gets the same page, but a real
        // site would skip counting it as a search here.
        _ = context.isPrefetch
        guard case .search(let query) = route, let query, !query.isEmpty else {
            return SearchPage(query: nil, results: [])
        }
        return SearchPage(query: query, results: Post.matching(query))
    }
}

struct NotFoundPage: PageContent {
    var meta: PageMeta {
        .status(title: "Page not found", description: "There is no page at this address.")
    }

    var content: some HTML {
        Heading("Page not found")
        p {
            "There is no page at this address. "
            Link(to: .home) { "Go to the home page" }
            "."
        }
    }
}
