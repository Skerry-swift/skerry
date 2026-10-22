import SwiftAstro

/// The header and footer on every page. The layout primitives (`Stack`, `Spacer`,
/// `.frame`, `.padding`) write the flexbox CSS for you; `styles.css` only sets colors and type.
struct SiteChrome: SiteLayout {
    var pageHeader: some HTML {
        header(.class("site-header")) {
            Stack(.horizontal, alignment: .center, spacing: 16) {
                Link(to: .home) {
                    Img(decorative: .faviconSvg, width: 28, height: 28, loading: .eager)
                    span { "{{SiteName}}" }
                }
                .attributes(.class("brand"))
                Spacer()
                Nav(label: "Main") {
                    ul(.class("nav-links")) {
                        li { Link(to: .home, fragment: HomePage.Anchors.features) { "Features" } }
                        li { Link(to: .home, fragment: HomePage.Anchors.faq) { "FAQ" } }
                    }
                }
            }
            .frame(maxWidth: .rem(64))
            .padding(.horizontal)
        }
    }

    var pageFooter: some HTML {
        footer(.class("site-footer")) {
            Stack(.horizontal, alignment: .center, spacing: 16) {
                p { "© 2026 {{SiteName}}" }
                Spacer()
                Link(to: .privacy) { "Privacy" }
            }
            .collapse(below: .rem(30))
            .frame(maxWidth: .rem(64))
            .padding(.horizontal)
        }
    }
}
