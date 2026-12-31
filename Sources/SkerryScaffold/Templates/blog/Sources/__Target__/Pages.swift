import Skerry
import SkerryContent

struct HomePage: PrerenderedPage {
    let posts: [Entry<Post>]

    var meta: PageMeta {
        PageMeta(
            title: siteName,
            description: "Notes and essays by \(author.name).",
            schema: .collection(posts.map { CollectionItem(.post(slug: $0.id), name: $0.title) })
        )
        .breadcrumbTitle("Home")
    }

    var content: some HTML {
        Stack(.vertical, spacing: 40) {
            header {
                Heading(siteName)
                p(.class("lede")) { "Notes and essays by \(author.name)." }
            }
            PostList(posts: posts)
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> HomePage {
        HomePage(posts: try await newestPosts(in: context.site))
    }
}

struct PostPage: PrerenderedPage {
    let post: Entry<Post>
    let older: Entry<Post>?
    let newer: Entry<Post>?

    var meta: PageMeta {
        PageMeta(
            title: post.title,
            description: post.summary,
            schema: .article(headline: post.title, published: post.date, modified: post.updated, author: author),
            image: post.socialImage
        )
        .breadcrumbs()
    }

    var content: some HTML {
        Stack(.vertical, spacing: 40) {
            Article(.class("prose")) {
                Breadcrumbs()
                Heading(post.title)
                PostDetails(post: post)
                Cover(post: post)
                post.body
                TagLinks(tags: post.tagList)
            }
            if older != nil || newer != nil {
                Nav(label: "More posts") {
                    ul(.class("more-posts")) {
                        if let older {
                            li {
                                span(.class("details")) { "Older" }
                                Link(to: .post(slug: older.id)) { older.title }
                            }
                        }
                        if let newer {
                            li(.class("newer")) {
                                span(.class("details")) { "Newer" }
                                Link(to: .post(slug: newer.id)) { newer.title }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    /// One page per post.
    static func routes(in site: Site<Route>) async throws -> [Route] {
        try await newestPosts(in: site).map { .post(slug: $0.id) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> PostPage {
        guard case .post(let slug) = route else { throw PageError.notFound }
        let posts = try await newestPosts(in: context.site)
        guard let index = posts.firstIndex(where: { $0.id == slug }) else { throw PageError.notFound }
        return PostPage(
            post: posts[index],
            older: index + 1 < posts.count ? posts[index + 1] : nil,
            newer: index > 0 ? posts[index - 1] : nil
        )
    }
}

struct TagPage: PrerenderedPage {
    let tag: PostTag
    let posts: [Entry<Post>]

    var meta: PageMeta {
        PageMeta(
            title: "Posts tagged “\(tag.name)”",
            description: "Everything on \(siteName) tagged “\(tag.name)”.",
            schema: .collection(posts.map { CollectionItem(.post(slug: $0.id), name: $0.title) })
        )
        .breadcrumbTitle(tag.name)
        .breadcrumbs()
    }

    var content: some HTML {
        Stack(.vertical, spacing: 40) {
            header {
                Breadcrumbs()
                Heading("Posts tagged “\(tag.name)”")
            }
            PostList(posts: posts)
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    /// One page per tag that a post uses.
    static func routes(in site: Site<Route>) async throws -> [Route] {
        let slugs = Set(try await newestPosts(in: site).flatMap(\.tagList).map(\.slug))
        return slugs.sorted().map { .tag(tag: $0) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> TagPage {
        guard case .tag(let slug) = route else { throw PageError.notFound }
        let posts = try await newestPosts(in: context.site).filter { $0.tagList.contains { $0.slug == slug } }
        // The newest post's spelling names the page.
        guard let tag = posts.first?.tagList.first(where: { $0.slug == slug }) else { throw PageError.notFound }
        return TagPage(tag: tag, posts: posts)
    }
}

struct AboutPage: PrerenderedPage {
    let text: Entry<PageText>

    var meta: PageMeta {
        PageMeta(title: text.title, description: text.summary, schema: .profile(author))
            .breadcrumbs()
    }

    var content: some HTML {
        Article(.class("prose")) {
            Breadcrumbs()
            Heading(text.title)
            text.body
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.about] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> AboutPage {
        AboutPage(text: try await pageTexts.entry("about"))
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
            p { Link(to: .home) { "See all posts" } }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }
}
