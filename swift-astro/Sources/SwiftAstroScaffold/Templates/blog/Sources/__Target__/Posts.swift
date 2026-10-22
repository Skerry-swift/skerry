import Foundation

/// One post. Posts are Swift values for now; Markdown content collections are planned.
struct Post: Sendable {
    let slug: String
    let title: String
    let summary: String
    let date: Date
    let paragraphs: [String]

    /// Newest first. Add a post here and it gets a page, a card on the home page and an
    /// entry in the sitemap.
    static let all: [Post] = [
        Post(
            slug: "second-post",
            title: "What I learned this week",
            summary: "A short post to show how the list, dates and links work.",
            date: day(2026, 10, 21),
            paragraphs: [
                "Each post is a value in Posts.swift. The slug becomes its address: this one is /posts/second-post/.",
                "Links to posts are typed, so renaming a slug without updating a link is a build error.",
            ]
        ),
        Post(
            slug: "hello-world",
            title: "Hello, world",
            summary: "The first post on {{SiteName}}.",
            date: day(2026, 10, 14),
            paragraphs: [
                "Welcome. Replace this post with your own, or delete it from Posts.swift.",
            ]
        ),
    ]

    static func find(_ slug: String) -> Post? { all.first { $0.slug == slug } }

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }
}
