#if Server && Database && Content
import Foundation
import Skerry
import SkerryContent

struct SearchPage: OnDemandPage {
    let query: String
    let results: [Entry<Post>]

    var meta: PageMeta {
        PageMeta(title: "Search", description: "Search Harbor Notes.", noindex: true)
    }

    var content: some HTML {
        Heading("Search")
        GetForm(to: Route.search(query: nil)) {
            Field("Search posts", name: "q", kind: .search, value: query)
            SubmitButton("Search")
        }
        for post in results {
            p { Link(to: .post(slug: post.id)) { post.title } }
        }
    }

    static func load(_ route: Route, in context: RequestContext<Route>) async throws -> SearchPage {
        guard case .search(let query, _) = route else { throw PageError.notFound }
        guard let query, !query.isEmpty else { return SearchPage(query: "", results: []) }
        let results = try await newestPosts().filter { $0.title.localizedCaseInsensitiveContains(query) }
        return SearchPage(query: query, results: results)
    }
}
#endif
