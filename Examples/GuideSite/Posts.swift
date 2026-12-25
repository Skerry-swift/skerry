#if Server && Database && Content
import Foundation
import Skerry
import SkerryContent

struct Post: Decodable, Sendable {
    let title: String
    let summary: String
    let date: Date
    var tags: [String]?
}

let posts = Collection<Post>(loader: .files("posts/*.md", in: .module))

func newestPosts() async throws -> [Entry<Post>] {
    try await posts.entries().sorted { $0.date > $1.date }
}

struct HomePage: PrerenderedPage {
    let posts: [Entry<Post>]

    var meta: PageMeta {
        PageMeta(title: "Harbor Notes", description: "Notes from the harbor.")
            .breadcrumbTitle("Home")
    }

    var content: some HTML {
        Heading("Harbor Notes")
        for post in posts {
            Article {
                Heading { Link(to: .post(slug: post.id)) { post.title } }
                p { Time(post.date) }
                p { post.summary }
            }
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> HomePage {
        HomePage(posts: try await newestPosts())
    }
}

struct PostPage: PrerenderedPage {
    let post: Entry<Post>

    enum Anchors: String, PageAnchor { case discuss }

    var meta: PageMeta {
        PageMeta(
            title: post.title,
            description: post.summary,
            schema: .article(headline: post.title, published: post.date)
        )
        .breadcrumbs()
    }

    var content: some HTML {
        Breadcrumbs()
        Article {
            Heading(post.title)
            p { Time(post.date) }
            Contents(post: post)
            post.body
            Section {
                Heading("Discuss this post", id: Anchors.discuss)
                p { "Questions are welcome in the guestbook." }
            }
        }
    }

    static func routes(in site: Site<Route>) async throws -> [Route] {
        try await posts.entries().map { .post(slug: $0.id) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> PostPage {
        guard case .post(let slug) = route else { throw PageError.notFound }
        return PostPage(post: try await posts.entry(slug))
    }
}

struct Contents: HTML {
    let post: Entry<Post>

    var body: some HTML {
        ul {
            for heading in post.body.headings where heading.depth == 1 {
                li { Link(to: .post(slug: post.id), fragment: Fragment(heading.id)) { heading.text } }
            }
        }
    }
}

struct ArchivePage: PrerenderedPage {
    let year: Int
    let entries: [Entry<Post>]

    var meta: PageMeta {
        PageMeta(title: "Posts from \(year)", description: "What we wrote in \(year).")
    }

    var content: some HTML {
        Heading("Posts from \(year)")
        ul {
            for post in entries {
                li { Link(to: .post(slug: post.id)) { post.title } }
            }
        }
    }

    static func year(of post: Entry<Post>) -> Int {
        Calendar(identifier: .gregorian).component(.year, from: post.date)
    }

    static func routes(in site: Site<Route>) async throws -> [Route] {
        Set(try await posts.entries().map(year)).map { .archive(year: $0) }
    }

    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> ArchivePage {
        guard case .archive(let year) = route else { throw PageError.notFound }
        return ArchivePage(year: year, entries: try await newestPosts().filter { Self.year(of: $0) == year })
    }
}
#endif
