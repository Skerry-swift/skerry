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

    public init(_ asset: PublicAsset, alt: String, width: Int, height: Int, loading: Loading = .lazy) {
        self.init(src: asset.href, alt: alt, width: width, height: height, loading: loading)
    }

    public init(src: String, alt: String, width: Int, height: Int, loading: Loading = .lazy) {
        precondition(!alt.trimmingCharacters(in: .whitespaces).isEmpty, "Img alt text is empty; use Img(decorative:) for images that carry no meaning")
        self.init(checkedSrc: src, alt: alt, width: width, height: height, loading: loading)
    }

    /// An image that adds nothing for screen-reader users: `alt=""`.
    public init(decorative asset: PublicAsset, width: Int, height: Int, loading: Loading = .lazy) {
        self.init(checkedSrc: asset.href, alt: "", width: width, height: height, loading: loading)
    }

    private init(checkedSrc src: String, alt: String, width: Int, height: Int, loading: Loading) {
        precondition(src.hasPrefix("/") || src.lowercased().hasPrefix("https://"), "Img src must be root-relative or https, got \(src)")
        self.src = src
        self.alt = alt
        self.width = width
        self.height = height
        self.loading = loading
    }

    public var body: some HTML {
        let context = RenderContext.current
        if src.lowercased().hasPrefix("https://"), let url = URL(string: src), let host = url.host {
            context?.recordImageOrigin("https://" + host + (url.port.map { ":\($0)" } ?? ""))
        }
        return Elementary.img(
            .src(src.hasPrefix("/") ? context?.href(src) ?? src : src), .alt(alt),
            .custom(name: "width", value: String(width)), .custom(name: "height", value: String(height)),
            .custom(name: "loading", value: loading.rawValue), .custom(name: "decoding", value: "async")
        )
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
