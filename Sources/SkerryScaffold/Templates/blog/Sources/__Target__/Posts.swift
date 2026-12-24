import Foundation
import Skerry
import SkerryContent

/// What the lines between the `---` at the top of a post hold. Add a property here and every
/// post must have it, unless it is optional.
struct Post: Decodable, Sendable {
    let title: String
    let summary: String
    let date: Date
}

/// The Markdown files in `Content/posts/`. Add one and it gets a page, a card on the home page
/// and an entry in the sitemap. Its file name is its address.
let posts = Collection<Post>(loader: .files("posts/*.md", in: .module))

/// Every post, newest first.
func newestPosts() async throws -> [Entry<Post>] {
    try await posts.entries().sorted { $0.date > $1.date }
}
