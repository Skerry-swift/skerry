import Elementary

// Layout primitives (DESIGN.md, Layout primitives): SwiftUI's vocabulary where the idea
// really matches, rendering plain flexbox and grid. Each primitive is a `div` with classes
// whose rules go into the page's generated layout stylesheet (LayoutStyles.swift), never
// into a `style` attribute, which the CSP's `style-src 'self'` would block.
//
// Where CSS and SwiftUI differ, CSS wins: stacks stretch their children unless given an
// alignment (SwiftUI centers them), content sizes itself and wraps, and responsiveness is a
// container query (`.collapse(below:)`), not a size class.

// MARK: - Lengths

/// A CSS length. Integer and float literals are CSS pixels, like SwiftUI's points:
/// `Stack(spacing: 12)`. Use `.rem` for sizes that should follow the reader's font size.
public struct Length: Sendable, Hashable, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral {
    enum Unit: String, Sendable {
        case px, rem, em, ch
        case percent = "%"
    }

    let value: Double
    let unit: Unit

    public init(integerLiteral value: Int) {
        self.init(Double(value), .px)
    }

    public init(floatLiteral value: Double) {
        self.init(value, .px)
    }

    init(_ value: Double, _ unit: Unit) {
        precondition(value.isFinite, "Length must be finite")
        self.value = value
        self.unit = unit
    }

    public static func px(_ value: Double) -> Length { Length(value, .px) }
    public static func rem(_ value: Double) -> Length { Length(value, .rem) }
    public static func em(_ value: Double) -> Length { Length(value, .em) }
    /// The width of `n` zeros in the current font; `.ch(65)` is a comfortable line length.
    public static func ch(_ value: Double) -> Length { Length(value, .ch) }
    public static func percent(_ value: Double) -> Length { Length(value, .percent) }
    public static let zero = Length(0, .px)

    private var number: String {
        value.rounded() == value && abs(value) < 1e9 ? String(Int(value)) : String(value)
    }

    /// `12px`, `1.5rem`, or `0`.
    var css: String {
        value == 0 ? "0" : number + unit.rawValue
    }

    /// The length inside a class name: `12px`, `1_5rem`, `50pct`.
    var token: String {
        let digits = number.replacingOccurrences(of: ".", with: "_").replacingOccurrences(of: "-", with: "m")
        return digits + (unit == .percent ? "pct" : unit.rawValue)
    }

    /// CSS pixels at the default 16 px font size, for the 320 px reflow estimate; nil when
    /// the length depends on its container.
    var estimatedPixels: Double? {
        switch unit {
        case .px: value
        case .rem, .em: value * 16
        case .ch: value * 8
        case .percent: nil
        }
    }
}

/// The 320 px wide viewport WCAG 1.4.10 (Reflow) asks content to fit without scrolling
/// sideways.
let reflowWidth: Double = 320

// MARK: - Stack and Spacer

/// A stack's direction, or the direction a `ScrollView` scrolls.
public enum Axis: Sendable, Hashable {
    case horizontal, vertical
}

/// How a stack places children across its axis (`align-items`). Use `leading`, `center`
/// and `trailing` in vertical stacks, and `top`, `center`, `bottom` or `firstTextBaseline`
/// in horizontal ones. Leading and trailing follow the text direction.
public enum LayoutAlignment: Sendable, Hashable {
    case leading, center, trailing, top, bottom, firstTextBaseline
    /// Children fill the cross axis. The default, as in CSS.
    case stretch

    var css: String {
        switch self {
        case .leading, .top: "start"
        case .center: "center"
        case .trailing, .bottom: "end"
        case .firstTextBaseline: "first baseline"
        case .stretch: "stretch"
        }
    }

    var token: String {
        switch self {
        case .leading, .top: "start"
        case .center: "center"
        case .trailing, .bottom: "end"
        case .firstTextBaseline: "baseline"
        case .stretch: "stretch"
        }
    }
}

/// `HStack` and `VStack` in one: a flexbox row or column with a gap.
///
/// ```swift
/// Stack(.horizontal, alignment: .center, spacing: 12) {
///     Img(decorative: .logoSvg, width: 28, height: 28)
///     Spacer()
///     Nav(label: "Main") { … }
/// }
/// .collapse(below: .px(480))   // a column when its container is narrower than 480 px
/// ```
public struct Stack<Content: HTML>: HTML {
    let axis: Axis
    let alignment: LayoutAlignment?
    let spacing: Length?
    let collapseBelow: Length?
    let content: Content

    public init(_ axis: Axis = .vertical, alignment: LayoutAlignment? = nil, spacing: Length? = nil, @HTMLBuilder content: () -> Content) {
        self.init(axis: axis, alignment: alignment, spacing: spacing, collapseBelow: nil, content: content())
    }

    init(axis: Axis, alignment: LayoutAlignment?, spacing: Length?, collapseBelow: Length?, content: Content) {
        self.axis = axis
        self.alignment = alignment
        self.spacing = spacing
        self.collapseBelow = collapseBelow
        self.content = content
    }

    var rules: [LayoutRule] {
        var rules = [axis == .horizontal
            ? LayoutRule("sk-hstack", ".sk-hstack{display:flex;flex-direction:row}")
            : LayoutRule("sk-vstack", ".sk-vstack{display:flex;flex-direction:column}")]
        if let spacing { rules.append(LayoutRules.gap(spacing)) }
        if let alignment {
            rules.append(LayoutRule("sk-align-" + alignment.token, ".sk-align-\(alignment.token){align-items:\(alignment.css)}"))
        }
        if let width = collapseBelow {
            let name = "sk-collapse-" + width.token
            rules.append(LayoutRule(name, "@container (width < \(width.css)){.\(name){flex-direction:column;align-items:stretch}}", order: .query))
        }
        return rules
    }

    public var body: some HTML<HTMLTag.div> {
        div(.class(LayoutRules.record(rules))) { content }
    }

    /// Turns a horizontal stack into a column when the space it has is narrower than
    /// `width`. The stack is wrapped in a `div` that is the query container, so it responds
    /// to its own space rather than the window's. A query container cannot take its width
    /// from its content, so the wrapper fills the width its parent offers.
    public func collapse(below width: Length) -> CollapsingStack<Content> {
        CollapsingStack(stack: Stack(axis: axis, alignment: alignment, spacing: spacing, collapseBelow: width, content: content))
    }
}

extension Stack: Sendable where Content: Sendable {}

/// A stack inside its own container-query container; see ``Stack/collapse(below:)``.
public struct CollapsingStack<Content: HTML>: HTML {
    let stack: Stack<Content>

    public var body: some HTML<HTMLTag.div> {
        div(.class(LayoutRules.record([LayoutRule("sk-container", ".sk-container{container-type:inline-size;inline-size:100%;box-sizing:border-box}")]))) { stack }
    }
}

extension CollapsingStack: Sendable where Content: Sendable {}

/// Takes up the free space along a stack's axis, pushing what follows to the far end.
public struct Spacer: HTML, Sendable {
    public init() {}

    public var body: some HTML<HTMLTag.div> {
        div(.class(LayoutRules.record([LayoutRule("sk-spacer", ".sk-spacer{flex-grow:1}")]))) {}
    }
}

// MARK: - Grid

/// One column of a ``Grid``.
public enum GridTrack: Sendable, Hashable {
    /// Exactly this wide.
    case fixed(Length)
    /// At least `min`, sharing the free space up to `max` (any width when `max` is nil).
    case flexible(min: Length = .zero, max: Length? = nil)

    var css: String {
        switch self {
        case .fixed(let length): length.css
        case .flexible(let min, let max): "minmax(\(min.css), \(max?.css ?? "1fr"))"
        }
    }

    var estimatedMinimum: Double {
        switch self {
        case .fixed(let length): length.estimatedPixels ?? 0
        case .flexible(let min, _): min.estimatedPixels ?? 0
        }
    }
}

/// A ``Grid``'s columns: as many as fit (`.adaptive`), or a fixed list of tracks.
public struct GridColumns: Sendable, Hashable, ExpressibleByArrayLiteral {
    let css: String
    /// Fixed widths a row needs at least, for the reflow estimate; 0 for adaptive columns.
    let estimatedMinimum: Double
    let trackCount: Int

    /// As many columns as fit, each at least `minimum` wide (or the whole row, when the row
    /// is narrower) and at most `maximum`, sharing the space when `maximum` is nil.
    public static func adaptive(minimum: Length, maximum: Length? = nil) -> GridColumns {
        // `min(…, 100%)` lets one column shrink below `minimum` in a narrow container, so an
        // adaptive grid always reflows at 320 px.
        GridColumns(css: "repeat(auto-fill, minmax(min(\(minimum.css), 100%), \(maximum?.css ?? "1fr")))", estimatedMinimum: 0, trackCount: 1)
    }

    public init(_ tracks: [GridTrack]) {
        precondition(!tracks.isEmpty, "Grid needs at least one column")
        css = tracks.map(\.css).joined(separator: " ")
        estimatedMinimum = tracks.map(\.estimatedMinimum).reduce(0, +)
        trackCount = tracks.count
    }

    public init(arrayLiteral tracks: GridTrack...) {
        self.init(tracks)
    }

    private init(css: String, estimatedMinimum: Double, trackCount: Int) {
        self.css = css
        self.estimatedMinimum = estimatedMinimum
        self.trackCount = trackCount
    }
}

/// `LazyVGrid` as CSS grid: `Grid(columns: .adaptive(minimum: .px(240)), spacing: 24)`, or
/// `Grid(columns: [.fixed(120), .flexible()])`. Children fill the cells in order.
public struct Grid<Content: HTML>: HTML {
    let columns: GridColumns
    let spacing: Length?
    let content: Content

    public init(columns: GridColumns, spacing: Length? = nil, @HTMLBuilder content: () -> Content) {
        self.columns = columns
        self.spacing = spacing
        self.content = content()
    }

    var rules: [LayoutRule] {
        let name = "sk-cols-" + LayoutRules.digest(columns.css)
        var rules = [
            LayoutRule("sk-grid", ".sk-grid{display:grid}"),
            LayoutRule(name, ".\(name){grid-template-columns:\(columns.css)}"),
        ]
        if let spacing { rules.append(LayoutRules.gap(spacing)) }
        return rules
    }

    var warnings: [String] {
        let gaps = Double(columns.trackCount - 1) * (spacing?.estimatedPixels ?? 0)
        let needed = columns.estimatedMinimum + gaps
        guard needed > reflowWidth else { return [] }
        return ["a Grid with columns \(columns.css) needs about \(Int(needed)) px, wider than a \(Int(reflowWidth)) px screen, so it scrolls sideways (WCAG 1.4.10 Reflow); use .adaptive(minimum:) or .flexible() columns"]
    }

    public var body: some HTML<HTMLTag.div> {
        div(.class(LayoutRules.record(rules, warnings: warnings))) { content }
    }
}

extension Grid: Sendable where Content: Sendable {}

// MARK: - Overlay

/// Where an ``Overlay`` places its children.
public enum OverlayAlignment: Sendable, Hashable {
    case center, top, bottom, leading, trailing
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    /// `place-items`: block axis, then inline axis.
    var css: String {
        switch self {
        case .center: "center"
        case .top: "start center"
        case .bottom: "end center"
        case .leading: "center start"
        case .trailing: "center end"
        case .topLeading: "start"
        case .topTrailing: "start end"
        case .bottomLeading: "end start"
        case .bottomTrailing: "end"
        }
    }

    var token: String {
        switch self {
        case .center: "center"
        case .top: "top"
        case .bottom: "bottom"
        case .leading: "leading"
        case .trailing: "trailing"
        case .topLeading: "top-leading"
        case .topTrailing: "top-trailing"
        case .bottomLeading: "bottom-leading"
        case .bottomTrailing: "bottom-trailing"
        }
    }
}

/// `ZStack`: children stacked in one grid cell, later ones on top. The cell grows to fit
/// its largest child, so text over an image never overflows. Children fill the cell unless
/// given an alignment.
public struct Overlay<Content: HTML>: HTML {
    let alignment: OverlayAlignment?
    let content: Content

    public init(alignment: OverlayAlignment? = nil, @HTMLBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    var rules: [LayoutRule] {
        var rules = [
            LayoutRule("sk-overlay", ".sk-overlay{display:grid}"),
            LayoutRule("sk-overlay", ".sk-overlay>*{grid-area:1/1}"),
        ]
        if let alignment {
            rules.append(LayoutRule("sk-place-" + alignment.token, ".sk-place-\(alignment.token){place-items:\(alignment.css)}"))
        }
        return rules
    }

    public var body: some HTML<HTMLTag.div> {
        div(.class(LayoutRules.record(rules))) { content }
    }
}

extension Overlay: Sendable where Content: Sendable {}

// MARK: - ScrollView

/// Where scrolling comes to rest on each child.
public enum ScrollSnap: String, Sendable, Hashable {
    case start, center, end
}

/// A scrolling region. A horizontal `ScrollView` lays its children out in a row, so a
/// carousel needs no inner stack: `ScrollView(.horizontal, spacing: 16, snap: .start)`.
///
/// Give it a `label` when it holds content people read: the region then gets a name and is
/// keyboard-focusable, so keyboard users can scroll it.
public struct ScrollView<Content: HTML>: HTML {
    let axis: Axis
    let spacing: Length?
    let snap: ScrollSnap?
    let label: String?
    let content: Content

    public init(_ axis: Axis = .vertical, spacing: Length? = nil, snap: ScrollSnap? = nil, label: String? = nil, @HTMLBuilder content: () -> Content) {
        self.axis = axis
        self.spacing = spacing
        self.snap = snap
        self.label = label
        self.content = content()
    }

    var rules: [LayoutRule] {
        var rules = axis == .horizontal
            ? [LayoutRule("sk-scroll-x", ".sk-scroll-x{display:flex;overflow-x:auto;overscroll-behavior-inline:contain}"),
               LayoutRule("sk-scroll-x", ".sk-scroll-x>*{flex:none}")]
            : [LayoutRule("sk-scroll-y", ".sk-scroll-y{display:flex;flex-direction:column;overflow-y:auto;overscroll-behavior-block:contain}")]
        if let spacing { rules.append(LayoutRules.gap(spacing)) }
        if let snap {
            let type = axis == .horizontal ? "x" : "y"
            rules.append(LayoutRule("sk-snap-" + type, ".sk-snap-\(type){scroll-snap-type:\(type) mandatory}"))
            rules.append(LayoutRule("sk-snap-" + snap.rawValue, ".sk-snap-\(snap.rawValue)>*{scroll-snap-align:\(snap.rawValue)}"))
        }
        return rules
    }

    public var body: some HTML<HTMLTag.div> {
        var attributes: [HTMLAttribute<HTMLTag.div>] = [.class(LayoutRules.record(rules))]
        if let label {
            attributes += [.custom(name: "role", value: "region"), .custom(name: "aria-label", value: label), .tabindex(0)]
        }
        return div(attributes: attributes) { content }
    }
}

extension ScrollView: Sendable where Content: Sendable {}

// MARK: - Modifiers: frame, padding, safe area

/// Edges for padding. `leading` and `trailing` follow the text direction, so right-to-left
/// pages flip.
public struct EdgeSet: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let top = EdgeSet(rawValue: 1)
    public static let bottom = EdgeSet(rawValue: 2)
    public static let leading = EdgeSet(rawValue: 4)
    public static let trailing = EdgeSet(rawValue: 8)
    public static let vertical: EdgeSet = [.top, .bottom]
    public static let horizontal: EdgeSet = [.leading, .trailing]
    public static let all: EdgeSet = [.top, .bottom, .leading, .trailing]
}

/// A frame size: a length, or `.fill` for all the space the parent offers.
public enum FrameLength: Sendable, Hashable, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral {
    /// `width: 100%`, or `flex: 1` inside a stack along its axis. SwiftUI's
    /// `.frame(maxWidth: .infinity)`.
    case fill
    case length(Length)

    public init(integerLiteral value: Int) { self = .length(Length(integerLiteral: value)) }
    public init(floatLiteral value: Double) { self = .length(Length(floatLiteral: value)) }

    public static func px(_ value: Double) -> FrameLength { .length(.px(value)) }
    public static func rem(_ value: Double) -> FrameLength { .length(.rem(value)) }
    public static func ch(_ value: Double) -> FrameLength { .length(.ch(value)) }
    public static func percent(_ value: Double) -> FrameLength { .length(.percent(value)) }
}

/// An element with layout classes added; what `.frame`, `.padding` and `.safeAreaPadding`
/// return. Modifiers chain, and `.attributes(…)` still works after them.
public struct LayoutModified<Content: HTML>: HTML where Content.Tag: MarkupTrait.AllowsAttributes {
    public typealias Tag = Content.Tag

    let content: Content
    let rules: [LayoutRule]
    let warnings: [String]

    public var body: _AttributedContent<Content> {
        content.attributes(.class(LayoutRules.record(rules, warnings: warnings)))
    }
}

extension LayoutModified: Sendable where Content: Sendable {}

public extension HTML where Tag: MarkupTrait.AllowsAttributes {
    /// Size limits, with logical properties: width is the inline size and height the block
    /// size. `.frame(maxWidth: .fill)` takes the whole row (or the free space in a
    /// horizontal stack); `.frame(maxWidth: .px(960))` is a centered column at most 960 px
    /// wide.
    func frame(
        width: FrameLength? = nil, height: FrameLength? = nil,
        minWidth: FrameLength? = nil, maxWidth: FrameLength? = nil,
        minHeight: FrameLength? = nil, maxHeight: FrameLength? = nil
    ) -> LayoutModified<Self> {
        var rules: [LayoutRule] = []
        var warnings: [String] = []
        func size(_ property: String, _ prefix: String, _ value: FrameLength?) {
            guard case .length(let length)? = value else { return }
            let name = "sk-\(prefix)-\(length.token)"
            rules.append(LayoutRule(name, ".\(name){\(property):\(length.css)}", order: .shorthand))
            if property == "inline-size" || property == "min-inline-size", let pixels = length.estimatedPixels, pixels > reflowWidth {
                warnings.append(".frame(\(prefix == "w" ? "width" : "minWidth"): \(length.css)) is wider than a \(Int(reflowWidth)) px screen, so it scrolls sideways (WCAG 1.4.10 Reflow); use maxWidth instead")
            }
        }
        size("inline-size", "w", width)
        size("block-size", "h", height)
        size("min-inline-size", "minw", minWidth)
        size("min-block-size", "minh", minHeight)
        size("max-block-size", "maxh", maxHeight)
        switch maxWidth {
        case .fill?:
            rules += [
                LayoutRule("sk-fill-width", ".sk-fill-width{inline-size:100%;box-sizing:border-box}", order: .shorthand),
                LayoutRule("sk-fill-width", ".sk-hstack>.sk-fill-width{flex:1 1 0%;min-inline-size:0}", order: .shorthand),
            ]
        case .length(let length)?:
            // SwiftUI centers a frame in its parent; a centered column is what this is for.
            let name = "sk-maxw-" + length.token
            rules.append(LayoutRule(name, ".\(name){max-inline-size:\(length.css);inline-size:100%;box-sizing:border-box;margin-inline:auto}", order: .shorthand))
        case nil:
            break
        }
        if case .fill? = maxHeight {
            rules += [
                LayoutRule("sk-fill-height", ".sk-fill-height{block-size:100%;box-sizing:border-box}", order: .shorthand),
                LayoutRule("sk-fill-height", ".sk-vstack>.sk-fill-height{flex:1 1 0%;min-block-size:0}", order: .shorthand),
            ]
        }
        if case .fill? = width { size("inline-size", "w", .percent(100)) }
        if case .fill? = height { size("block-size", "h", .percent(100)) }
        if case .fill? = minWidth { size("min-inline-size", "minw", .percent(100)) }
        if case .fill? = minHeight { size("min-block-size", "minh", .percent(100)) }
        return LayoutModified(content: self, rules: rules, warnings: warnings)
    }

    /// Padding on every edge: 1 rem by default, which follows the reader's font size.
    func padding(_ length: Length = .rem(1)) -> LayoutModified<Self> {
        padding(.all, length)
    }

    /// Padding on some edges: `.padding(.horizontal, 24)`, `.padding(.leading, 8)`.
    func padding(_ edges: EdgeSet, _ length: Length = .rem(1)) -> LayoutModified<Self> {
        LayoutModified(content: self, rules: LayoutRules.padding(edges, length), warnings: [])
    }

    /// Names this element for view transitions, so it moves from where it is on one page to
    /// where the element with the same name is on the next. A name may be on only one element
    /// of a page. Needs ``Site/viewTransitions``.
    func transitionName(_ name: String) -> LayoutModified<Self> {
        precondition(
            name.first?.isLetter == true && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && !["none", "auto"].contains(name),
            "transitionName must be letters, digits and hyphens, starting with a letter, got \(name)"
        )
        let className = "sk-vt-" + name
        return LayoutModified(content: self, rules: [LayoutRule(className, ".\(className){view-transition-name:\(name)}")], warnings: [])
    }

    /// Padding that keeps content clear of a phone's notch, rounded corners and home
    /// indicator (`env(safe-area-inset-*)`), plus `length`. Using it extends the page under
    /// those areas (`viewport-fit=cover`), so pair it with a background that fills them.
    ///
    /// CSS cannot add two paddings on one edge, so this replaces `.padding` on the edges it
    /// names: write `.safeAreaPadding(.horizontal, 20)`, not `.padding(.horizontal, 20)` with
    /// `.safeAreaPadding(.horizontal)`.
    func safeAreaPadding(_ edges: EdgeSet = .all, _ length: Length = .zero) -> LayoutModified<Self> {
        var rules: [LayoutRule] = []
        // The insets are physical, so leading and trailing take the larger side, which keeps
        // right-to-left pages clear too.
        let sides: [(EdgeSet, String, String, String)] = [
            (.top, "top", "padding-block-start", "env(safe-area-inset-top,0px)"),
            (.bottom, "bottom", "padding-block-end", "env(safe-area-inset-bottom,0px)"),
            (.leading, "leading", "padding-inline-start", "max(env(safe-area-inset-left,0px),env(safe-area-inset-right,0px))"),
            (.trailing, "trailing", "padding-inline-end", "max(env(safe-area-inset-left,0px),env(safe-area-inset-right,0px))"),
        ]
        for (edge, name, property, inset) in sides where edges.contains(edge) {
            let className = "sk-safe-\(name)-\(length.token)"
            let value = length.value == 0 ? inset : "calc(\(inset) + \(length.css))"
            rules.append(LayoutRule(className, ".\(className){\(property):\(value)}", order: .edge))
        }
        return LayoutModified(content: self, rules: rules, warnings: [])
    }
}

// MARK: - Rules

enum LayoutRules {
    static func gap(_ length: Length) -> LayoutRule {
        LayoutRule("sk-gap-" + length.token, ".sk-gap-\(length.token){gap:\(length.css)}")
    }

    static func padding(_ edges: EdgeSet, _ length: Length) -> [LayoutRule] {
        if edges == .all {
            return [LayoutRule("sk-p-" + length.token, ".sk-p-\(length.token){padding:\(length.css)}", order: .shorthand)]
        }
        let sides: [(EdgeSet, String, String)] = [
            (.top, "pt", "padding-block-start"), (.bottom, "pb", "padding-block-end"),
            (.leading, "ps", "padding-inline-start"), (.trailing, "pe", "padding-inline-end"),
        ]
        return sides.filter { edges.contains($0.0) }.map { _, prefix, property in
            LayoutRule("sk-\(prefix)-\(length.token)", ".sk-\(prefix)-\(length.token){\(property):\(length.css)}", order: .edge)
        }
    }

    /// Records rules on the page being rendered and returns their class names.
    static func record(_ rules: [LayoutRule], warnings: [String] = []) -> String {
        RenderContext.current?.recordLayout(rules, warnings: warnings)
        var seen: Set<String> = []
        return rules.map(\.className).filter { seen.insert($0).inserted }.joined(separator: " ")
    }

    /// A short, stable name for a value that cannot be spelled in a class name.
    static func digest(_ value: String) -> String {
        String(SHA256.hex(Array(value.utf8)).prefix(8))
    }
}
