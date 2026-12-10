/// A `<meta>` tag the framework does not write itself, such as `theme-color`, set site-wide
/// with `Site(meta:)` or per page with ``PageMeta/meta(_:)``. Tags the framework owns
/// (description, viewport, robots, Open Graph basics) cannot be set this way, and
/// `http-equiv` is not offered: the security headers own it.
public struct HeadMeta: Sendable, Hashable {
    enum Key: Sendable, Hashable {
        case name(String)
        case property(String)
    }

    let key: Key
    let content: String
    let media: String?

    /// `<meta name="…" content="…">`, with an optional `media` query.
    public static func name(_ name: String, content: String, media: String? = nil) -> HeadMeta {
        HeadMeta(key: .name(name), content: content, media: media)
    }

    /// `<meta property="…" content="…">`, for Open Graph extras such as `og:video`.
    public static func property(_ property: String, content: String) -> HeadMeta {
        HeadMeta(key: .property(property), content: content, media: nil)
    }

    /// The browser UI color: `.themeColor("#f05138")`, or one per color scheme with
    /// `media: "(prefers-color-scheme: dark)"`.
    public static func themeColor(_ color: String, media: String? = nil) -> HeadMeta {
        .name("theme-color", content: color, media: media)
    }

    /// Two tags count as the same when they share a name and media query, so a page's tag
    /// replaces the site's.
    var identity: String {
        switch key {
        case .name(let name): "name:" + name.lowercased() + "|" + (media ?? "")
        case .property(let property): "property:" + property.lowercased()
        }
    }

    /// Why this tag cannot be set by hand, or nil when it can.
    var reservedReason: String? {
        switch key {
        case .name(let name):
            switch name.lowercased() {
            case "description": "use PageMeta(description:)"
            case "viewport": "the framework writes the viewport; PageMeta cannot disable zooming"
            case "robots", "googlebot": "use PageMeta(noindex:) or Site(robots:)"
            case "referrer": "the referrer policy comes from the site's SecurityPolicy"
            case "twitter:card": "the framework picks the card from PageMeta(image:)"
            default: nil
            }
        case .property(let property):
            switch property.lowercased() {
            case "og:type": "use PageMeta(schema:), which sets og:type"
            case "og:title", "og:description", "og:url", "og:site_name", "og:locale":
                "the framework writes \(property) from PageMeta and Site"
            case let p where p.hasPrefix("og:image"): "use PageMeta(image:)"
            case "article:published_time", "article:modified_time": "use PageMeta(schema: .article(…))"
            default: nil
            }
        }
    }

    var description: String {
        switch key {
        case .name(let name): "<meta name=\"\(name)\">"
        case .property(let property): "<meta property=\"\(property)\">"
        }
    }

    /// Site tags first, with any a page sets again replaced by the page's.
    static func merged(site: [HeadMeta], page: [HeadMeta]) -> [HeadMeta] {
        let pageKeys = Set(page.map(\.identity))
        return site.filter { !pageKeys.contains($0.identity) } + page
    }
}
