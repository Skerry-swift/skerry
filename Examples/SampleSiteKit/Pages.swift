import SampleShared
import Skerry
import SkerryAssets

struct HomePage: PrerenderedPage, UsesFonts {
    let posts: [Post]

    static let fonts: [FontUse] = [.sourceSerif.preload(weights: [400])]

    var meta: PageMeta {
        PageMeta(
            title: "Field Notes",
            description: "Notes on building a zero-JavaScript Swift web framework.",
            schema: .collection(posts.map { CollectionItem(.post(slug: $0.slug), name: $0.title) })
        )
        .breadcrumbTitle("Home")
    }

    var content: some HTML {
        Heading("Field Notes")
        // The largest image above the fold: eager, with fetchpriority="high".
        Image(.harbour, alt: "Blue and amber light over a harbour at dawn", priority: true)
        p { "Notes on building a web framework where the Swift compiler checks the whole stack." }
        Section(.class("posts")) {
            Heading("Latest posts")
            for post in posts {
                PostSummary(post: post)
            }
        }
        Section(.class("notebook")) {
            Heading("From the notebook")
            // Below the fold: lazy, sizes="auto".
            figure {
                Image(.field, alt: "A green field under scattered cloud", sizes: "(min-width: 42rem) 40rem, 100vw")
                figcaption { "Where the first sketches were written." }
            }
            figure {
                Image(.diagram, alt: "Soft blocks of colour standing in for a build diagram")
                figcaption { "A placeholder for the build pipeline diagram." }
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

struct PostPage: PrerenderedPage, UsesFonts {
    let post: Post

    static let fonts: [FontUse] = [.sourceSerif.preload(weights: [400])]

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
        .breadcrumbs()
    }

    var content: some HTML {
        // Home › this post, from the route hierarchy (/posts/ is not a route, so / is the parent).
        Breadcrumbs()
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
            .cache(.public(maxAge: .hours(1)))  // rarely changes; still revalidated by ETag
    }

    var content: some HTML {
        Article {
            Heading("About")
            p { "\(author.name) writes about \(author.jobTitle ?? "software")." }
            p { ExternalLink("https://github.com/example") { "Code on GitHub" } }
            p { Link(to: .subscribe) { "Get new posts by email" } }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.about] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> AboutPage { AboutPage() }
}

/// Rendered on demand: the results depend on `?q=` and `?page=`, both typed by the route.
struct SearchPage: OnDemandPage {
    static let perPage = 2

    let query: String?
    let page: Int
    let results: [Post]

    var title: String { query.map { "Posts matching “\($0)”" } ?? "Search" }
    var pageCount: Int { max(1, (results.count + Self.perPage - 1) / Self.perPage) }
    var shown: ArraySlice<Post> { results.dropFirst((page - 1) * Self.perPage).prefix(Self.perPage) }

    var meta: PageMeta {
        PageMeta(title: title, description: "Search results on Field Notes.")
    }

    var content: some HTML {
        Heading(title)
        GetForm(to: Route.search(query: nil)) {
            Field("Search posts", name: "q", kind: .search, value: query)
            SubmitButton("Search")
        }
        if query != nil && results.isEmpty {
            p { "Nothing matches yet." }
        }
        for post in shown {
            PostSummary(post: post)
        }
        if pageCount > 1 {
            Nav(label: "Result pages") {
                ul {
                    if page > 1 {
                        li { Link(to: .search(query: query, page: page - 1)) { "Previous" } }
                    }
                    li { "Page \(page) of \(pageCount)" }
                    if page < pageCount {
                        li { Link(to: .search(query: query, page: page + 1)) { "Next" } }
                    }
                }
            }
        }
    }

    // No sitemapRoutes: search URLs stay out of the sitemap, and robots.txt disallows them.

    static func load(_ route: Route, in context: RequestContext<Route>) throws -> SearchPage {
        // Only on-demand pages see the request; a real site would skip counting a
        // prefetch as a search here.
        _ = context.isPrefetch
        guard case .search(let query, let page) = route else { throw PageError.notFound }
        guard let query, !query.isEmpty else { return SearchPage(query: nil, page: 1, results: []) }
        let results = Post.matching(query)
        let result = SearchPage(query: query, page: page, results: results)
        if page < 1 || page > result.pageCount {
            throw PageError.redirect(to: Route.search(query: query), permanent: false)
        }
        return result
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

/// Shown with status 500 when a page fails. It never includes error details.
struct ErrorPage: PageContent {
    var meta: PageMeta {
        .status(title: "Something went wrong", description: "This page could not be shown.")
    }

    var content: some HTML {
        Heading("Something went wrong")
        p {
            "This page could not be shown. "
            Link(to: .home) { "Go to the home page" }
            "."
        }
    }
}
