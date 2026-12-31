import Elementary
import Foundation

// MARK: - Links

/// A link to one of the site's routes. Takes a route case, never a string, so a renamed
/// case breaks the build instead of the link. Adds `aria-current="page"` when the route is
/// the page being rendered.
public struct Link<Route: Routable, Content: HTML>: HTML {
    let route: Route
    let fragment: (any AnchorID)?
    let content: Content

    public init(to route: Route, @HTMLBuilder content: () -> Content) {
        self.route = route
        self.fragment = nil
        self.content = content()
    }

    /// A link to a heading named by the target page's `Anchors` enum, for example
    /// `Link(to: .post(slug: "hello"), fragment: PostPage.Anchors.installation)`. The build
    /// fails unless the route renders with that page type and the heading is there.
    public init<A: PageAnchor>(to route: Route, fragment: A, @HTMLBuilder content: () -> Content) {
        self.route = route
        self.fragment = fragment
        self.content = content()
    }

    /// A link to a heading with a site-wide `Fragment` id, for anchors shared across pages.
    public init(to route: Route, fragment: Fragment, @HTMLBuilder content: () -> Content) {
        self.route = route
        self.fragment = fragment
        self.content = content()
    }

    public var body: some HTML<HTMLTag.a> {
        let context = RenderContext.current
        context?.record(route)
        if let fragment { context?.record(route, anchor: fragment) }
        let href = (context?.href(route.path) ?? route.path) + (fragment.map { "#" + $0.id } ?? "")
        var attributes: [HTMLAttribute<HTMLTag.a>] = [.href(href)]
        if fragment == nil, context?.currentPath == route.path {
            attributes.append(.custom(name: "aria-current", value: "page"))
        }
        if let outer = RenderContext.insideLink {
            context?.contentModel("a link to \(href) is inside the link to \(outer); HTML does not allow <a> inside <a>")
        }
        return a(attributes: attributes) { LinkContent(href: href, content: content) }
    }
}

extension Link: Sendable where Content: Sendable {}

/// A link that leaves the site. Only `https:`, `http:` and `mailto:` URLs are accepted, so
/// a `javascript:` URL from content cannot become a link.
public struct ExternalLink<Content: HTML>: HTML {
    let url: String
    let content: Content

    public init(_ url: String, @HTMLBuilder content: () -> Content) {
        let lowered = url.lowercased()
        precondition(
            lowered.hasPrefix("https://") || lowered.hasPrefix("http://") || lowered.hasPrefix("mailto:"),
            "ExternalLink only accepts https:, http: and mailto: URLs, got \(url)"
        )
        self.url = url
        self.content = content()
    }

    public var body: some HTML<HTMLTag.a> {
        if let outer = RenderContext.insideLink {
            RenderContext.current?.contentModel("a link to \(url) is inside the link to \(outer); HTML does not allow <a> inside <a>")
        }
        return a(.href(url)) { LinkContent(href: url, content: content) }
    }
}

extension ExternalLink: Sendable where Content: Sendable {}

/// A link's content, rendered with the link marked as open so a nested link is caught.
struct LinkContent<Content: HTML>: HTML {
    let href: String
    let content: Content

    var body: some HTML {
        content.environment(RenderContext.$insideLink, href)
    }
}

// MARK: - Headings and sectioning

/// A heading whose level (`h1`-`h6`) comes from how deeply it is nested in `Section`,
/// `Article`, `Aside` and `Nav`. Authors never pick a number, so levels cannot skip.
///
/// Give a heading an `id:` to make it a link target; `Link(to:fragment:)` then checks it.
public struct Heading<Content: HTML>: HTML {
    let content: Content
    let anchor: AnyAnchor?

    public init(@HTMLBuilder content: () -> Content) {
        self.anchor = nil
        self.content = content()
    }

    /// A heading with a site-wide `Fragment` id (or none, for `nil`).
    public init(id anchor: Fragment?, @HTMLBuilder content: () -> Content) {
        self.anchor = anchor.map(AnyAnchor.init)
        self.content = content()
    }

    /// A heading whose id comes from the page's `Anchors` enum: `Heading(id: Anchors.installation)`.
    public init<A: PageAnchor>(id anchor: A, @HTMLBuilder content: () -> Content) {
        self.anchor = AnyAnchor(anchor)
        self.content = content()
    }

    public var body: some HTML {
        let outline = Outline.current
        outline.markHeading()
        if let anchor, let context = RenderContext.current {
            context.recordAnchor(anchor.id)
            for alias in anchor.aliases { context.recordAnchor(alias) }
        }
        return HeadingTag(level: outline.level, anchor: anchor, content: content)
    }
}

extension Heading: Sendable where Content: Sendable {}

public extension Heading where Content == HTMLText {
    init(_ text: String) {
        self.init { HTMLText(text) }
    }

    init(_ text: String, id anchor: Fragment?) {
        self.init(id: anchor) { HTMLText(text) }
    }

    init<A: PageAnchor>(_ text: String, id anchor: A) {
        self.init(id: anchor) { HTMLText(text) }
    }
}

struct HeadingTag<Content: HTML>: HTML {
    let level: Int
    let anchor: AnyAnchor?
    let content: Content

    var body: some HTML {
        let inner = AnchoredContent(aliases: anchor?.aliases ?? [], content: content)
        switch level {
        case 1: h1(attributes: idAttribute()) { inner }
        case 2: h2(attributes: idAttribute()) { inner }
        case 3: h3(attributes: idAttribute()) { inner }
        case 4: h4(attributes: idAttribute()) { inner }
        case 5: h5(attributes: idAttribute()) { inner }
        default: h6(attributes: idAttribute()) { inner }
        }
    }

    private func idAttribute<Tag: MarkupTrait.AllowsAttributes>() -> [HTMLAttribute<Tag>] {
        anchor.map { [.id($0.id)] } ?? []
    }
}

/// Old ids of a renamed heading, as empty spans, so existing deep links keep working.
struct AnchoredContent<Content: HTML>: HTML {
    let aliases: [String]
    let content: Content

    var body: some HTML {
        for alias in aliases {
            span(.id(alias)) {}
        }
        content
    }
}


/// `<section>`; headings inside it are one level deeper than the heading before it.
public struct Section<Content: HTML>: HTML {
    let content: Content
    let attributes: [HTMLAttribute<HTMLTag.section>]

    public init(_ attributes: HTMLAttribute<HTMLTag.section>..., @HTMLBuilder content: () -> Content) {
        self.attributes = attributes
        self.content = content()
    }

    public var body: some HTML<HTMLTag.section> {
        section(attributes: attributes) { content }
            .environment(Outline.$current, Outline.current.child())
    }
}

extension Section: Sendable where Content: Sendable {}

/// `<article>`: a self-contained composition such as a post or a card.
public struct Article<Content: HTML>: HTML {
    let content: Content
    let attributes: [HTMLAttribute<HTMLTag.article>]

    public init(_ attributes: HTMLAttribute<HTMLTag.article>..., @HTMLBuilder content: () -> Content) {
        self.attributes = attributes
        self.content = content()
    }

    public var body: some HTML<HTMLTag.article> {
        article(attributes: attributes) { content }
            .environment(Outline.$current, Outline.current.child())
    }
}

extension Article: Sendable where Content: Sendable {}

/// `<aside>`: content tangential to its surroundings.
public struct Aside<Content: HTML>: HTML {
    let content: Content
    let attributes: [HTMLAttribute<HTMLTag.aside>]

    public init(_ attributes: HTMLAttribute<HTMLTag.aside>..., @HTMLBuilder content: () -> Content) {
        self.attributes = attributes
        self.content = content()
    }

    public var body: some HTML<HTMLTag.aside> {
        aside(attributes: attributes) { content }
            .environment(Outline.$current, Outline.current.child())
    }
}

extension Aside: Sendable where Content: Sendable {}

/// `<nav>` with a required accessible name, so screen-reader users can tell several
/// navigation landmarks apart.
public struct Nav<Content: HTML>: HTML {
    let label: String
    let content: Content

    public init(label: String, @HTMLBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    public var body: some HTML<HTMLTag.nav> {
        nav(.custom(name: "aria-label", value: label)) { content }
            .environment(Outline.$current, Outline.current.child())
    }
}

extension Nav: Sendable where Content: Sendable {}

// MARK: - Time

/// `<time datetime="…">` with a machine-readable value and a human-readable date in the
/// site's language. Dates are shown in UTC so the static build is the same everywhere.
public struct Time: HTML, Sendable {
    public enum Style: Sendable {
        /// `2026-10-01` in `datetime`, "October 1, 2026" as text.
        case date
        /// Full ISO 8601 timestamp in `datetime`, date and time as text.
        case dateTime
    }

    let date: Date
    let style: Style

    public init(_ date: Date, style: Style = .date) {
        self.date = date
        self.style = style
    }

    public var body: some HTML<HTMLTag.time> {
        let language = RenderContext.current?.language ?? "en"
        let machine = style == .date ? ISODate.day(date) : ISODate.timestamp(date)
        return time(.custom(name: "datetime", value: machine)) {
            HTMLText(ISODate.display(date, language: language, includeTime: style == .dateTime))
        }
    }
}

/// Date formatting for every page, so it must be cheap: ISO 8601 values are formatted by
/// hand from `gmtime_r`, and the display formatter is created once per language and shared
/// behind a lock (`DateFormatter` is not `Sendable`).
enum ISODate {
    private static func utcParts(_ date: Date) -> tm {
        var seconds = time_t(date.timeIntervalSince1970.rounded(.down))
        var parts = tm()
        gmtime_r(&seconds, &parts)
        return parts
    }

    private static func pad(_ n: Int32, _ width: Int) -> String {
        let digits = String(n)
        return digits.count >= width ? digits : String(repeating: "0", count: width - digits.count) + digits
    }

    /// `2026-10-12`
    static func day(_ date: Date) -> String {
        let t = utcParts(date)
        return pad(t.tm_year + 1900, 4) + "-" + pad(t.tm_mon + 1, 2) + "-" + pad(t.tm_mday, 2)
    }

    /// `2026-10-12T09:00:00Z`
    static func timestamp(_ date: Date) -> String {
        let t = utcParts(date)
        return day(date) + "T" + pad(t.tm_hour, 2) + ":" + pad(t.tm_min, 2) + ":" + pad(t.tm_sec, 2) + "Z"
    }

    private final class FormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var formatters: [String: DateFormatter] = [:]

        func string(_ date: Date, language: String, includeTime: Bool) -> String {
            lock.lock()
            defer { lock.unlock() }
            let key = language + (includeTime ? "|time" : "")
            let formatter: DateFormatter
            if let cached = formatters[key] {
                formatter = cached
            } else {
                formatter = DateFormatter()
                formatter.locale = Locale(identifier: language)
                formatter.timeZone = TimeZone(identifier: "UTC")
                formatter.dateStyle = .long
                formatter.timeStyle = includeTime ? .short : .none
                formatters[key] = formatter
            }
            return formatter.string(from: date)
        }
    }

    private static let cache = FormatterCache()

    static func display(_ date: Date, language: String, includeTime: Bool) -> String {
        cache.string(date, language: language, includeTime: includeTime)
    }
}

extension Calendar {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
}

/// How urgently a screen reader speaks a change in an ``Announce``.
public enum Politeness: Sendable {
    /// When the reader next pauses.
    case polite
    /// At once, interrupting. For errors that cannot wait.
    case assertive
}

/// A live region: a screen reader speaks what a script or a live update puts inside it.
public struct Announce<Content: HTML>: HTML {
    let politeness: Politeness
    let content: Content

    public init(_ politeness: Politeness = .polite, @HTMLBuilder content: () -> Content) {
        self.politeness = politeness
        self.content = content()
    }

    public var body: some HTML {
        div(.custom(name: "role", value: politeness == .polite ? "status" : "alert")) { content }
    }
}

extension Announce: Sendable where Content: Sendable {}
