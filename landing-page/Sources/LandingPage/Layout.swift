import SwiftAstro

struct LandingLayout: SiteLayout {
    var pageHeader: some HTML {
        header(.class("site-header")) {
            div(.class("container bar")) {
                Link(to: .home) {
                    Img(decorative: .logoSvg, width: 28, height: 28, loading: .eager)
                    span { "swift-astro" }
                }
                .attributes(.class("brand"))
                Nav(label: "Main") {
                    ul(.class("nav-links")) {
                        li { Link(to: .docs) { "Docs" } }
                        li { Link(to: .about) { "About" } }
                        li { OutboundLink(githubURL, "GitHub") }
                    }
                }
            }
        }
    }

    var pageFooter: some HTML {
        footer(.class("site-footer")) {
            div(.class("container footer-grid")) {
                div(.class("footer-brand")) {
                    p(.class("brand")) {
                        Img(decorative: .logoSvg, width: 24, height: 24)
                        span { "swift-astro" }
                    }
                    p(.class("muted")) { "HTML-first websites, typed end to end in Swift." }
                }
                Nav(label: "Footer") {
                    ul(.class("footer-links")) {
                        li { Link(to: .docs) { "Documentation" } }
                        li { Link(to: .about) { "About" } }
                        li { Link(to: .privacy) { "Privacy" } }
                        li { OutboundLink(githubURL, "Source on GitHub") }
                    }
                }
                p(.class("muted small legal")) {
                    "© 2026 the swift-astro contributors. Built with swift-astro; this page ships no JavaScript."
                }
            }
        }
    }
}

/// `ExternalLink` is not `Sendable`, and `li { }` requires `Sendable` content, so
/// `li { ExternalLink(url) { "GitHub" } }` does not compile. This wrapper is.
struct OutboundLink: HTML, Sendable {
    let url: String
    let label: String
    init(_ url: String, _ label: String) { self.url = url; self.label = label }
    var body: some HTML { ExternalLink(url) { label } }
}
