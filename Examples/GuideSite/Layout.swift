#if Server && Database && Content
import Skerry

struct SiteChrome: SiteLayout {
    var pageHeader: some HTML {
        header(.class("site-header")) {
            Stack(.horizontal, alignment: .center, spacing: 16) {
                Link(to: .home) { "Harbor Notes" }
                Spacer()
                Nav(label: "Main") {
                    ul {
                        li { Link(to: .about) { "About" } }
                        li { Link(to: .guestbook) { "Guestbook" } }
                    }
                }
            }
            .collapse(below: .rem(30))
            .frame(maxWidth: .rem(64))
        }
    }

    var pageFooter: some HTML {
        footer { p { "© 2026 Ada Example" } }
    }
}

struct Topics: HTML {
    var body: some HTML {
        Section {
            Heading("Topics")
            Grid(columns: .adaptive(minimum: .rem(16)), spacing: 24) {
                Article(.class("card")) { Heading("Tides"); p { "When to go out." } }
                Article(.class("card")) { Heading("Boats"); p { "What to go out in." } }
            }
        }
        .padding(.all, .rem(2))
    }
}

struct NotFoundPage: PageContent {
    var meta: PageMeta {
        .status(title: "Page not found", description: "There is no page at this address.")
    }

    var content: some HTML {
        Heading("Page not found")
        p { Link(to: .home) { "Go to the home page" } }
    }
}
#endif
