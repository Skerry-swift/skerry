import Elementary
import Foundation

// MARK: - Lists: `li` only inside `ul` or `ol`

/// A list item. It is not `HTML`, so it can only appear inside `ul { }` or `ol { }`, whose
/// builder accepts nothing else: `li` outside a list, or a `p` directly in a `ul`, does not
/// compile. Use `for` loops (not `ForEach`) to build items.
public struct li<Content: HTML>: Sendable where Content: Sendable {
    let element: Elementary.li<Content>

    public init(_ attributes: HTMLAttribute<HTMLTag.li>..., @HTMLBuilder content: () -> Content) {
        element = Elementary.li(attributes: attributes, content: content)
    }
}

extension li where Content == HTMLText {
    public init(_ text: String) {
        self.init { HTMLText(text) }
    }
}

@resultBuilder
public enum ListItemBuilder {
    public static func buildExpression<C>(_ item: li<C>) -> Elementary.li<C> { item.element }
    public static func buildBlock() -> EmptyContent { EmptyContent() }
    public static func buildBlock<C>(_ content: C) -> C { content }
    public static func buildBlock<each C>(_ content: repeat each C) -> _TupleContent<repeat each C> {
        ContentBuilder.buildBlock(repeat each content)
    }
    public static func buildIf<C>(_ content: C?) -> C? { content }
    public static func buildEither<T, F>(first: T) -> _ConditionalContent<T, F> { ContentBuilder.buildEither(first: first) }
    public static func buildEither<T, F>(second: F) -> _ConditionalContent<T, F> { ContentBuilder.buildEither(second: second) }
    public static func buildArray<C>(_ items: [C]) -> _ArrayContent<C> { ContentBuilder.buildArray(items) }
}

/// `<ul>`; its content can only be `li` items.
public struct ul<Items: HTML>: HTML {
    let attributes: [HTMLAttribute<HTMLTag.ul>]
    let items: Items

    public init(_ attributes: HTMLAttribute<HTMLTag.ul>..., @ListItemBuilder items: () -> Items) {
        self.attributes = attributes
        self.items = items()
    }

    public var body: some HTML<HTMLTag.ul> {
        Elementary.ul(attributes: attributes) { items }
    }
}

/// `<ol>`; its content can only be `li` items.
public struct ol<Items: HTML>: HTML {
    let attributes: [HTMLAttribute<HTMLTag.ol>]
    let items: Items

    public init(_ attributes: HTMLAttribute<HTMLTag.ol>..., @ListItemBuilder items: () -> Items) {
        self.attributes = attributes
        self.items = items()
    }

    public var body: some HTML<HTMLTag.ol> {
        Elementary.ol(attributes: attributes) { items }
    }
}

extension ul: Sendable where Items: Sendable {}
extension ol: Sendable where Items: Sendable {}

// MARK: - Images: `alt` required

/// `<img>` with required `alt` and intrinsic size, lazy by default. Decorative images say
/// so explicitly and get `alt=""`. Remote images must be allowed by
/// `SecurityPolicy.allowImages(from:)`, or the build fails. A root-relative `src` is
/// relative to the site's root and gets its ``Site/basePath``. Responsive `srcset` and
/// formats come with `Image` in phase 2.
public struct Img: HTML, Sendable {
    public enum Loading: String, Sendable {
        case lazy, eager
    }

    let src: String
    let alt: String
    let width: Int
    let height: Int
    let loading: Loading
    /// The `Public/` file, when an indexable image is served at its permanent address.
    var permanent: PublicAsset?
    var indexable = true

    /// An indexable image, as they are by default, is served at a permanent `/media/` address
    /// and listed in the sitemap. `indexable: false` keeps its hashed URL and leaves it out.
    public init(_ asset: PublicAsset, alt: String, width: Int, height: Int, loading: Loading = .lazy, indexable: Bool = true) {
        self.init(src: asset.href, alt: alt, width: width, height: height, loading: loading, indexable: indexable)
        permanent = indexable ? asset : nil
    }

    public init(src: String, alt: String, width: Int, height: Int, loading: Loading = .lazy, indexable: Bool = true) {
        precondition(!alt.trimmingCharacters(in: .whitespaces).isEmpty, "Img alt text is empty; use Img(decorative:) for images that carry no meaning")
        self.init(checkedSrc: src, alt: alt, width: width, height: height, loading: loading)
        self.indexable = indexable
    }

    /// An image that adds nothing for screen-reader users: `alt=""`. Never indexable.
    public init(decorative asset: PublicAsset, width: Int, height: Int, loading: Loading = .lazy) {
        self.init(checkedSrc: asset.href, alt: "", width: width, height: height, loading: loading)
        indexable = false
    }

    private init(checkedSrc src: String, alt: String, width: Int, height: Int, loading: Loading) {
        precondition(src.hasPrefix("/") || src.lowercased().hasPrefix("https://"), "Img src must be root-relative or https, got \(src)")
        self.src = src
        self.alt = alt
        self.width = width
        self.height = height
        self.loading = loading
    }

    /// Typed as `img`, so it takes attributes: `Img(…).attributes(.class("logo"))`.
    public var body: some HTML<HTMLTag.img> {
        let context = RenderContext.current
        if src.lowercased().hasPrefix("https://"), let url = URL(string: src), let host = url.host {
            context?.recordImageOrigin("https://" + host + (url.port.map { ":\($0)" } ?? ""))
        }
        var src = src
        if indexable {
            if let permanent { src = PermanentFile.record(permanent) }
            if src.hasPrefix("/") { context?.record(ImageListing(path: src)) }
        }
        return Elementary.img(
            .src(src.hasPrefix("/") ? context?.href(src) ?? src : src), .alt(alt),
            .custom(name: "width", value: String(width)), .custom(name: "height", value: String(height)),
            .custom(name: "loading", value: loading.rawValue), .custom(name: "decoding", value: "async")
        )
    }
}

/// When a `<source>` of a `Picture` or an `Image` is shown: in a narrow window, in dark
/// mode, or both.
package struct ScreenCondition: Sendable {
    package let below: Length?
    package let dark: Bool

    package init(below: Length?, dark: Bool) {
        precondition(below.map { $0.estimatedPixels != nil } ?? true, "a window's width cannot be a percentage")
        self.below = below
        self.dark = dark
    }

    package var media: String {
        [below.map { "(width < \($0.css))" }, dark ? "(prefers-color-scheme: dark)" : nil].compactMap { $0 }.joined(separator: " and ")
    }

    /// The browser takes the first source that matches, so the narrowest windows come first,
    /// dark ahead of light at each width, and dark mode at any width last.
    package static func ordered<T>(_ items: [T], by condition: (T) -> ScreenCondition) -> [T] {
        func rank(_ item: T) -> (Double, Int) {
            let condition = condition(item)
            return (condition.below?.estimatedPixels ?? .infinity, condition.dark ? 0 : 1)
        }
        return items.sorted { rank($0) < rank($1) }
    }
}

/// One image that differs by the reader's screen: a dark version, a tighter crop on a narrow
/// window, or both. A `<picture>`, so the browser downloads only the file it shows, even when
/// loading eagerly. Attributes go on `<picture>`. For one large image in several formats and
/// widths, use `Image` from `SkerryAssets`.
///
///     Picture(.heroJpg, alt: "The harbour", width: 1200, height: 600, sources: [
///         .narrower(than: .rem(40), .heroCropJpg, width: 600, height: 600),
///         .dark(.heroDarkJpg),
///     ])
///
/// A narrow window wins over dark mode; give the crop its own `dark:` file for both.
public struct Picture: HTML, Sendable {
    /// A file shown instead of the main one while its condition holds. `.dark` follows the
    /// system's setting, not a theme switch of the page's own.
    public struct Source: Sendable {
        let asset: PublicAsset
        let condition: ScreenCondition
        /// Set when the file's shape differs from the main one's, so nothing shifts.
        let size: (width: Int, height: Int)?
        var darkAsset: PublicAsset?

        /// Shown in dark mode.
        public static func dark(_ asset: PublicAsset) -> Source {
            Source(asset: asset, condition: ScreenCondition(below: nil, dark: true), size: nil)
        }

        /// Shown in a window narrower than `width`, and `dark` there in dark mode.
        public static func narrower(than width: Length, _ asset: PublicAsset, width imageWidth: Int, height: Int, dark: PublicAsset? = nil) -> Source {
            Source(asset: asset, condition: ScreenCondition(below: width, dark: false), size: (imageWidth, height), darkAsset: dark)
        }
    }

    let image: Img
    let sources: [Source]

    /// `indexable` is about the main file, as for ``Img``; the sources are never listed.
    public init(_ asset: PublicAsset, alt: String, width: Int, height: Int, loading: Img.Loading = .lazy, indexable: Bool = true, sources: [Source]) {
        image = Img(asset, alt: alt, width: width, height: height, loading: loading, indexable: indexable)
        self.sources = sources
    }

    /// A picture that adds nothing for screen-reader users: `alt=""`.
    public init(decorative asset: PublicAsset, width: Int, height: Int, loading: Img.Loading = .lazy, sources: [Source]) {
        image = Img(decorative: asset, width: width, height: height, loading: loading)
        self.sources = sources
    }

    /// The sources in the order the browser should try them.
    private var ordered: [Source] {
        let all = sources.flatMap { source in
            (source.darkAsset.map { [Source(asset: $0, condition: ScreenCondition(below: source.condition.below, dark: true), size: source.size)] } ?? []) + [source]
        }
        return ScreenCondition.ordered(all, by: \.condition)
    }

    public var body: some HTML<HTMLTag.picture> {
        let context = RenderContext.current
        return Elementary.picture {
            for source in ordered {
                element(source, href: context?.href(source.asset.href) ?? source.asset.href)
            }
            image
        }
    }

    private func element(_ source: Source, href: String) -> Elementary.source {
        var attributes: [HTMLAttribute<HTMLTag.source>] = [.custom(name: "media", value: source.condition.media), .custom(name: "srcset", value: href)]
        if let size = source.size {
            attributes += [.custom(name: "width", value: String(size.width)), .custom(name: "height", value: String(size.height))]
        }
        return Elementary.source(attributes: attributes)
    }
}

// MARK: - Form fields: a label for every input

/// A labelled `<input>`: the label is a required argument and is tied to the input with a
/// generated, page-unique id. For ``GetForm``; `Form` in `SkerryActions` makes its fields from
/// the action's input type.
public struct Field: HTML, Sendable {
    public enum Kind: String, Sendable {
        case text, search, email, url, number, tel
    }

    let label: String
    let name: String
    let kind: Kind
    let value: String?
    let required: Bool

    public init(_ label: String, name: String, kind: Kind = .text, value: String? = nil, required: Bool = false) {
        precondition(!label.trimmingCharacters(in: .whitespaces).isEmpty, "Field needs a visible label")
        self.label = label
        self.name = name
        self.kind = kind
        self.value = value
        self.required = required
    }

    public var body: some HTML {
        let id = RenderContext.current?.uniqueID("field-" + name) ?? "field-" + name
        var attributes: [HTMLAttribute<HTMLTag.input>] = [.id(id), .name(name), .custom(name: "type", value: kind.rawValue)]
        if let value { attributes.append(.value(value)) }
        if required { attributes.append(.custom(name: "required", value: nil)) }
        return Group {
            Elementary.label(.custom(name: "for", value: id)) { label }
            Elementary.input(attributes: attributes)
        }
    }
}

/// `<form method="get">` to one of the site's routes: search and filter forms that work
/// without JavaScript. Forms that change something
/// use `Form` and `Action`, from `SkerryActions`.
public struct GetForm<Route: Routable, Content: HTML>: HTML {
    let route: Route
    let content: Content

    public init(to route: Route, @HTMLBuilder content: () -> Content) {
        self.route = route
        self.content = content()
    }

    public var body: some HTML<HTMLTag.form> {
        let context = RenderContext.current
        context?.record(route)
        let action = route.location.segments.isEmpty ? "/" : RouteLocation(route.location.segments).href
        return Elementary.form(.custom(name: "method", value: "get"), .action(context?.href(action) ?? action)) {
            content
        }
    }
}

extension GetForm: Sendable where Content: Sendable {}

/// `<button type="submit">`.
public struct SubmitButton: HTML, Sendable {
    let label: String

    public init(_ label: String) {
        self.label = label
    }

    public var body: some HTML<HTMLTag.button> {
        Elementary.button(.type(.submit)) { label }
    }
}
