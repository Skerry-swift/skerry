import Foundation
import SwiftAstroShared

/// A blog post. Phase 4 replaces this hard-coded list with `Collection<Post>` read from
/// Markdown; the pages will not change.
public struct Post: Sendable, Hashable {
    public let slug: String
    public let title: String
    public let summary: String
    public let date: Date
    public let updated: Date?
    public let tags: [String]
    public let body: [String]
    /// Titled sections after the body; a section with an anchor can be linked to.
    public var sections: [Section] = []

    public struct Section: Sendable, Hashable {
        public let title: String
        public let anchor: Fragment?
        public let paragraphs: [String]
    }

    init(slug: String, title: String, summary: String, date: Date, updated: Date?, tags: [String], body: [String], sections: [Section] = []) {
        self.slug = slug
        self.title = title
        self.summary = summary
        self.date = date
        self.updated = updated
        self.tags = tags
        self.body = body
        self.sections = sections
    }

    public static func find(_ slug: String) -> Post? {
        all.first { $0.slug == slug }
    }

    public static func matching(_ query: String) -> [Post] {
        let q = query.lowercased()
        return all.filter { $0.title.lowercased().contains(q) || $0.tags.contains(q) || $0.summary.lowercased().contains(q) }
    }

    /// Newest first.
    public static let all: [Post] = [
        Post(
            slug: "escaping-by-default",
            title: "Escaping <script> & other \"surprises\"",
            summary: "Why every string is escaped unless you write RawHTML(unsafe:), with a title that tries to break out.",
            date: day(2026, 10, 12), updated: day(2026, 10, 14), tags: ["security", "swift"],
            body: [
                "This title contains <script>alert(1)</script>, an ampersand & and quotes \"like these\". None of it becomes markup.",
                "The JSON-LD for this page carries the same text, with < > and & written as \\u escapes so it cannot close the script element.",
            ]
        ),
        Post(
            slug: "typed-routes",
            title: "Typed routes and links",
            summary: "Routes are an enum, so a renamed case breaks the build instead of a link.",
            date: day(2026, 10, 5), updated: nil, tags: ["swift", "routing"],
            body: [
                "Link(to:) takes a Route case. The current page's link gets aria-current=\"page\" without anyone remembering to add it.",
                "Each case says whether it is prerendered or rendered on demand, and the default is prerendered.",
            ],
            sections: [
                Section(title: "How links are checked", anchor: .linkChecking, paragraphs: [
                    "The build records every Link while it renders. A link to a route no page builds, or to a heading id the target page does not have, fails the build.",
                ]),
                Section(title: "Old URLs", anchor: nil, paragraphs: [
                    "Posts used to live under /blog/. The route history turns those URLs into permanent redirects.",
                ]),
            ]
        ),
        Post(
            slug: "hello-world",
            title: "Hello, world",
            summary: "The first post on a site that ships zero JavaScript.",
            date: day(2026, 9, 28), updated: nil, tags: ["meta"],
            body: [
                "This page is plain HTML. It works with JavaScript disabled because there is no JavaScript.",
            ]
        ),
    ]

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 9))!
    }
}

extension Fragment {
    /// "How links are checked" on the typed-routes post. It used to be `#checking`.
    public static let linkChecking = Fragment("link-checking", aliases: ["checking"])
}
