import Foundation
import Skerry
import SkerryContent

/// What the lines between the `---` at the top of a post hold. Add a property here and every
/// post must have it, unless it is optional.
struct Post: Decodable, Sendable {
    let title: String
    let summary: String
    let date: Date
    /// When the post last changed in a way readers should know about.
    var updated: Date?
    var tags: [String]?
    /// A picture in `Public/`, such as `covers/writing.svg`, 1200×630. A `.jpg` or `.png` is
    /// also the picture that link previews show.
    var cover: String?
    /// What the cover shows, for people who can't see it.
    var coverAlt: String?
    /// `draft: true` shows the post under `skerry dev` and leaves it out of the built site.
    var draft: Bool?
}

/// The Markdown files in `Content/posts/`. Add one and it gets a page, a card on the home
/// page, and an entry in the feed and the sitemap. Its file name is its address.
let posts = Collection<Post>(loader: .files("posts/*.md", in: .module))

/// The posts a reader of this site can see, newest first.
func newestPosts(in site: Site<Route>) async throws -> [Entry<Post>] {
    try await posts.entries()
        .filter { $0.draft != true || site.stage == .development }
        .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
}

/// A tag, as written in a post, and its address: "Field notes" is at `/tags/field-notes/`.
struct PostTag: Hashable, Sendable {
    let name: String
    let slug: String

    init(_ name: String) {
        self.name = name
        slug = name.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: "-")
    }
}

extension Post {
    var tagList: [PostTag] { (tags ?? []).map(PostTag.init) }
}

extension Post {
    var coverAsset: PublicAsset? {
        cover.flatMap { name in PublicAsset.all.first { $0.source == name } }
    }

    /// The cover for link previews. Crawlers don't show SVG.
    var socialImage: SocialImage? {
        guard let asset = coverAsset, let coverAlt, !asset.source.hasSuffix(".svg") else { return nil }
        return SocialImage(asset, alt: coverAlt, width: 1200, height: 630)
    }
}

/// The lines at the top of a page that isn't a post.
struct PageText: Decodable, Sendable {
    let title: String
    let summary: String
}

/// The Markdown files in `Content/pages/`. `AboutPage` shows `about.md`.
let pageTexts = Collection<PageText>(loader: .files("pages/*.md", in: .module))

/// The Atom feed at `/feed.xml`. Every page links to it, so feed readers find it.
let feed = GeneratedFile<Route>.feed { site in
    try await newestPosts(in: site).map { post in
        FeedItem(
            route: .post(slug: post.id), title: post.title, summary: post.summary,
            published: post.date, updated: post.updated
        )
    }
}
