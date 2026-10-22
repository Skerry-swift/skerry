import SwiftAstro

struct HomePage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: AppInfo.name, description: AppInfo.tagline)
    }

    var content: some HTML {
        // A div, not a Section, so its heading is the page's h1 and the sections below get h2.
        div(.class("hero")) {
            Stack(.vertical, alignment: .center, spacing: 16) {
                Heading(AppInfo.name)
                p(.class("lede")) { AppInfo.tagline }
                ExternalLink(AppInfo.appStoreURL) { "Download on the App Store" }
                    .attributes(.class("button primary"))
            }
            .frame(maxWidth: .rem(40))
            .padding(.vertical, .rem(4))
            .padding(.horizontal)
        }
        Section {
            Heading("What it does")
            p { AppInfo.description }
            Grid(columns: .adaptive(minimum: .rem(16)), spacing: 24) {
                for (title, text) in AppInfo.features {
                    Article(.class("card")) {
                        Heading(title)
                        p { text }
                    }
                }
            }
        }
        .frame(maxWidth: .rem(64))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.home] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage { HomePage() }
}

struct SupportPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "Support", description: "Get help with \(AppInfo.name).")
            .breadcrumbs()
    }

    var content: some HTML {
        Article {
            Breadcrumbs()
            Heading("Support")
            p {
                "Email "
                ExternalLink("mailto:\(AppInfo.supportEmail)") { AppInfo.supportEmail }
                " and we will answer within two working days."
            }
            Section {
                Heading("Common questions")
                details {
                    summary { "How do I restore a purchase?" }
                    p { "Answer the question here." }
                }
                details {
                    summary { "Does it sync between devices?" }
                    p { "Answer the question here." }
                }
            }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.support] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> SupportPage { SupportPage() }
}

struct PrivacyPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(
            title: "Privacy",
            description: "What \(AppInfo.name) and this website collect.",
            lastModified: AppInfo.privacyUpdated
        )
        .breadcrumbs()
    }

    var content: some HTML {
        Article {
            Breadcrumbs()
            Heading("Privacy")
            p(.class("muted")) {
                "Last updated "
                Time(AppInfo.privacyUpdated)
            }
            Section {
                Heading("The app")
                p { "Describe what the app collects, why, and where it is stored. It should match your App Store privacy label." }
            }
            Section {
                Heading("This website")
                p { "This site sets no cookies, runs no JavaScript and uses no analytics." }
            }
        }
        .frame(maxWidth: .rem(44))
        .padding(.all, .rem(2))
    }

    static func routes(in site: Site<Route>) -> [Route] { [.privacy] }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> PrivacyPage { PrivacyPage() }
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
