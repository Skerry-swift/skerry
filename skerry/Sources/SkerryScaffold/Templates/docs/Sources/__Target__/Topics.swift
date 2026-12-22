/// One page of documentation. Topics are Swift values for now; Markdown content
/// collections are planned.
struct Topic: Sendable {
    struct Part: Sendable {
        let heading: String
        let paragraphs: [String]
    }

    let slug: String
    let title: String
    let summary: String
    let paragraphs: [String]
    var parts: [Part] = []

    /// In sidebar order. Add a topic here and it gets a page and a sidebar entry.
    static let all: [Topic] = [
        Topic(
            slug: "install",
            title: "Install",
            summary: "Install {{SiteName}} and check that it works.",
            paragraphs: ["Describe how to install your project here."],
            parts: [
                Part(heading: "Requirements", paragraphs: ["List what people need first."]),
                Part(heading: "Check it works", paragraphs: ["Give one command and the output they should see."]),
            ]
        ),
        Topic(
            slug: "basics",
            title: "The basics",
            summary: "The ideas you need before anything else.",
            paragraphs: ["Explain the two or three ideas everything else builds on."]
        ),
        Topic(
            slug: "faq",
            title: "Questions",
            summary: "Answers to common questions.",
            paragraphs: ["Collect the questions people actually ask."]
        ),
    ]

    static func find(_ slug: String) -> Topic? { all.first { $0.slug == slug } }
}
