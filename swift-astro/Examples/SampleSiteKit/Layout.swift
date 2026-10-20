import SampleShared
import SwiftAstro

struct SampleLayout: SiteLayout {
    var pageHeader: some HTML {
        header(.class("site-header")) {
            Link(to: .home) {
                Img(decorative: .faviconSvg, width: 24, height: 24, loading: .eager)
                " Field Notes"
            }
            .attributes(.class("site-title"))
            Nav(label: "Main") {
                ul {
                    li { Link(to: .home) { "Posts" } }
                    li { Link(to: .about) { "About" } }
                }
            }
        }
    }

    var pageFooter: some HTML {
        footer(.class("site-footer")) {
            p {
                "© 2026 Ada Example · "
                ExternalLink("https://github.com/example") { "GitHub" }
            }
        }
    }
}
