import Foundation

/// Everything a page puts in `<head>`: title, description, canonical URL, Open Graph and
/// one JSON-LD `@graph`. Authors state intent; `Page` writes the tags.
public struct PageMeta<Route: Routable>: Sendable {
    public enum Canonical: Sendable {
        /// The route being rendered. The default.
        case current
        /// Another route, for duplicate content.
        case route(Route)
        /// No canonical link (status pages).
        case none
    }

    public var title: String
    public var description: String
    public var canonical: Canonical
    public var kind: PageKind<Route>
    /// Nodes added to the page's one JSON-LD `@graph` beside the ones `kind` writes, such as
    /// `SoftwareSourceCode` or `FAQPage`. Never add a second `application/ld+json` block.
    public var extraSchema: [any SchemaNode]
    public var image: SocialImage?
    /// Adds `<meta name="robots" content="noindex">` and leaves the page out of the sitemap.
    public var noindex: Bool
    /// `lastmod` in the sitemap. Defaults to the article's modified or published date.
    public var lastModified: Date?
    /// `Cache-Control` for the page; see ``cache(_:)``.
    public var cachePolicy: CachePolicy = .default
    /// The page shows a breadcrumb trail and lists it in JSON-LD; see ``breadcrumbs()``.
    public var showsBreadcrumbs = false
    /// The name this page has in breadcrumb trails, its own and its descendants'. Defaults
    /// to `title`.
    public var breadcrumbTitle: String?
    /// `<title>` goes through the site's title template (`%s · Site name`). See ``exactTitle()``.
    public var usesTitleTemplate = true
    /// Extra `<meta>` tags; they replace site-wide tags with the same name.
    public var headMeta: [HeadMeta] = []

    public init(
        title: String,
        description: String,
        canonical: Route? = nil,
        schema kind: PageKind<Route> = .website,
        extraSchema: [any SchemaNode] = [],
        image: SocialImage? = nil,
        noindex: Bool = false,
        lastModified: Date? = nil
    ) {
        self.title = title
        self.description = description
        self.canonical = canonical.map(Canonical.route) ?? .current
        self.kind = kind
        self.extraSchema = extraSchema
        self.image = image
        self.noindex = noindex
        self.lastModified = lastModified
    }

    /// Overrides the default cache headers: `.cache(.public(maxAge: .minutes(5)))`.
    public func cache(_ policy: CachePolicy) -> Self {
        var copy = self
        copy.cachePolicy = policy
        return copy
    }

    /// Gives the page a breadcrumb trail from the route hierarchy: `Breadcrumbs()` renders
    /// it, and the JSON-LD gains a `BreadcrumbList`.
    public func breadcrumbs() -> Self {
        var copy = self
        copy.showsBreadcrumbs = true
        return copy
    }

    /// A shorter name for this page in breadcrumb trails, such as "Blog" for a page titled
    /// "All posts on the blog".
    public func breadcrumbTitle(_ title: String) -> Self {
        var copy = self
        copy.breadcrumbTitle = title
        return copy
    }

    /// Uses `title` as the whole `<title>`, without the site's title template: a home page
    /// titled just "skerry", for example.
    public func exactTitle() -> Self {
        var copy = self
        copy.usesTitleTemplate = false
        return copy
    }

    /// Adds `<meta>` tags to this page, such as `.meta(.themeColor("#111"))`.
    public func meta(_ tags: HeadMeta...) -> Self {
        var copy = self
        copy.headMeta += tags
        return copy
    }

    /// Meta for a page that has no URL of its own, such as the not-found page.
    public static func status(title: String, description: String) -> Self {
        var meta = PageMeta(title: title, description: description, noindex: true)
        meta.canonical = .none
        return meta
    }

    var sitemapDate: Date? {
        if let lastModified { return lastModified }
        if case .article(let info) = kind { return info.modified ?? info.published }
        return nil
    }

    var openGraphType: String {
        switch kind {
        case .article: "article"
        case .profile: "profile"
        case .website, .collection, .game, .discussion, .howTo: "website"
        }
    }
}

/// The image social cards and JSON-LD use. `alt` is required.
public struct SocialImage: Sendable {
    public var url: String
    public var alt: String
    public var width: Int?
    public var height: Int?
    /// What an extension needs to make the file, recorded on the pages that name the image.
    package var record: (any Sendable)?

    /// `url` is absolute or root-relative; root-relative URLs are resolved against the site URL.
    public init(url: String, alt: String, width: Int? = nil, height: Int? = nil) {
        self.url = url
        self.alt = alt
        self.width = width
        self.height = height
    }

    public init(_ asset: PublicAsset, alt: String, width: Int? = nil, height: Int? = nil) {
        self.init(url: asset.href, alt: alt, width: width, height: height)
    }
}
