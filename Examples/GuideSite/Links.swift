#if Server && Database && Content
import Skerry

/// The links shown in "Routes and links".
struct LinkExamples: HTML {
    var body: some HTML {
        p {
            Link(to: .about) { "About" }
            Link(to: .post(slug: "hello-world")) { "The first post" }
            Link(to: .search(query: "tides", page: 2)) { "More about tides" }
            Link(to: .post(slug: "hello-world"), fragment: PostPage.Anchors.discuss) { "Discuss it" }
            ExternalLink("https://www.swift.org") { "Swift" }
        }
    }
}

extension Route {
    public static let history: [RouteChange] = [
        .renamed(from: "/blog/:slug") { .post(slug: $0["slug"]) },
        .removed("/team", redirectTo: .about),
    ]
}

#endif
