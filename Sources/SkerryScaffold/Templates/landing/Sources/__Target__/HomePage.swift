import Skerry

struct Feature: Sendable {
    let title: String
    let text: String
}

let features = [
    Feature(title: "Fast", text: "Pages are plain HTML, built ahead of time, so they load before you notice."),
    Feature(title: "Private", text: "No cookies, no trackers and no scripts. Nothing to consent to."),
    Feature(title: "Accessible", text: "Landmarks, heading levels and a skip link come with every page."),
]

/// Shown on the home page, and given to search engines as structured data.
let questions = [
    (question: "Does it cost anything?", answer: "Say what it costs here, plainly."),
    (question: "Where is my data stored?", answer: "Nowhere. This site sets no cookies and runs no scripts."),
]

struct HomePage: PrerenderedPage {
    /// Headings other pages can link to: `Link(to: .home, fragment: HomePage.Anchors.faq)`.
    enum Anchors: String, PageAnchor {
        case features, faq
    }

    var meta: PageMeta {
        PageMeta(
            // Say what it is: people search for that more than for a name.
            title: "\(siteName): do the one thing, beautifully",
            description: "\(siteName) helps you do the one thing it does, quickly and privately.",
            extraSchema: [FAQPage(questions.map { Question($0.question, answer: $0.answer) })]
            // For link previews, put a 1200×630 og.png in Public/ and add:
            // image: SocialImage(.ogPng, alt: "What the picture shows", width: 1200, height: 630)
        )
        .exactTitle()
    }

    var content: some HTML {
        // A div, not a Section, so its heading is the page's h1 and the sections below get h2.
        div(.class("hero")) {
            Stack(.vertical, alignment: .center, spacing: 16) {
                Heading("Do the one thing, beautifully")
                p(.class("lede")) { "Replace this sentence with what your product does and who it is for." }
                Stack(.horizontal, spacing: 12) {
                    Link(to: .home, fragment: Anchors.features) { "See how it works" }
                        .attributes(.class("button primary"))
                    Link(to: .home, fragment: Anchors.faq) { "Questions" }
                        .attributes(.class("button"))
                }
            }
            .frame(maxWidth: .rem(40))
            .padding(.vertical, .rem(4))
            .padding(.horizontal)
        }
        Section(.class("band")) {
            Heading("Why people like it", id: Anchors.features)
            Grid(columns: .adaptive(minimum: .rem(16)), spacing: 24) {
                for feature in features {
                    Article(.class("card")) {
                        Heading(feature.title)
                        p { feature.text }
                    }
                }
            }
        }
        .frame(maxWidth: .rem(64))
        .padding(.all, .rem(2))
        Section(.class("band")) {
            Heading("Questions", id: Anchors.faq)
            for item in questions {
                details {
                    summary { item.question }
                    p { item.answer }
                }
            }
            p {
                "More in the "
                Link(to: .privacy) { "privacy policy" }
                "."
            }
        }
        .frame(maxWidth: .rem(48))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage { HomePage() }
}

struct NotFoundPage: PageContent {
    var meta: PageMeta {
        .status(title: "Page not found", description: "There is no page at this address.")
    }

    var content: some HTML {
        Stack(.vertical, alignment: .center, spacing: 16) {
            Heading("Page not found")
            p { "There is no page at this address. It may have moved, or the link may be mistyped." }
            Link(to: .home) { "Go to the home page" }
                .attributes(.class("button primary"))
        }
        .padding(.vertical, .rem(4))
    }
}
