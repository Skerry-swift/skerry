import Skerry

/// The header and footer on every page. The layout primitives (`Stack`, `Spacer`,
/// `.frame`, `.padding`) write the flexbox CSS for you; `styles.css` only sets colors and type.
struct SiteChrome: SiteLayout {
    var pageHeader: some HTML {
        header(.class("site-header")) {
            Stack(.horizontal, alignment: .center, spacing: 16) {
                Link(to: .home) {
                    Img(decorative: .faviconSvg, width: 28, height: 28, loading: .eager)
                    span { "\(siteName) docs" }
                }
                .attributes(.class("brand"))
                Spacer()
                Nav(label: "Main") {
                    ul(.class("nav-links")) {
                        li { Link(to: .topic(slug: "install")) { "Get started" } }
                    }
                }
            }
            .frame(maxWidth: .rem(72))
            .padding(.horizontal)
        }
    }

    var pageFooter: some HTML {
        footer(.class("site-footer")) {
            p { "© 2026 \(siteName)" }
                .frame(maxWidth: .rem(72))
                .padding(.horizontal)
        }
    }
}
