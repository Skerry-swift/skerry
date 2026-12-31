import Elementary
import Foundation
import Synchronization

// CSS written from Swift. A `Style` is a named class: its declarations go into the page's
// generated stylesheet, never into a `style` attribute, so `style-src 'self'` allows them.

/// A class with CSS rules, applied with `.style(_:)`. The element gets the class under the
/// style's name, so the site's own CSS can target it, and wins over it.
///
///     let card = Style("card") {
///         Padding(.rem(1))
///         CornerRadius(8)
///         RawCSS("&:has(img) { padding: 0 }")
///     }
///
///     div { … }.style(card)
///
/// Styles on one element apply in the order of their names, not the order they are chained.
public struct Style: Sendable, Hashable {
    public let name: String
    let css: String

    public init(_ name: StaticString, @StyleBuilder _ items: () -> [any StyleItem]) {
        let name = "\(name)"
        precondition(
            name.first?.isASCII == true && name.first?.isLetter == true && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") },
            "Style name must be letters, digits, hyphens and underscores, starting with a letter, got \(name)"
        )
        self.name = name
        css = ".\(name){" + items().map(\.css).joined(separator: "\n") + "}"
    }

    var rule: LayoutRule { LayoutRule(name, css, order: .style) }
}

/// One line of a ``Style``.
public protocol StyleItem: Sendable {
    var css: String { get }
}

@resultBuilder
public enum StyleBuilder {
    public static func buildExpression(_ item: any StyleItem) -> [any StyleItem] { [item] }
    public static func buildBlock(_ items: [any StyleItem]...) -> [any StyleItem] { items.flatMap { $0 } }
    public static func buildOptional(_ items: [any StyleItem]?) -> [any StyleItem] { items ?? [] }
    public static func buildEither(first items: [any StyleItem]) -> [any StyleItem] { items }
    public static func buildEither(second items: [any StyleItem]) -> [any StyleItem] { items }
    public static func buildArray(_ items: [[any StyleItem]]) -> [any StyleItem] { items.flatMap { $0 } }
}

/// CSS written as CSS, placed inside the style's rule: declarations, and nested rules such as
/// `&:hover { … }` or `@container (width > 30rem) { … }`. It takes only text written in the
/// source, so nothing a visitor or a content file says can reach the stylesheet. Nesting
/// needs ``Site/processStylesheets(with:)`` to reach older browsers.
public struct RawCSS: StyleItem {
    public let css: String

    public init(_ css: StaticString) {
        let text = "\(css)"
        precondition(Self.isBalanced(text), "RawCSS has unbalanced braces, comments or quotes, so it would spill out of its rule: \(text)")
        // A last declaration without its semicolon must not run into the next item.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.css = trimmed.isEmpty || trimmed.hasSuffix("}") || trimmed.hasSuffix(";") || trimmed.hasSuffix("*/") ? trimmed : trimmed + ";"
    }

    /// Whether every brace, comment and string that `css` opens is closed, and no brace
    /// closes one it did not open.
    static func isBalanced(_ css: String) -> Bool {
        var depth = 0
        var quote: Character?
        var comment = false
        var previous: Character = " "
        var escaped = false
        for character in css {
            if comment {
                if previous == "*" && character == "/" { comment = false; previous = " "; continue }
            } else if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if previous == "/" && character == "*" {
                comment = true
                previous = " "
                continue
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth < 0 { return false }
            }
            previous = character
        }
        return depth == 0 && quote == nil && !comment && !escaped
    }
}

/// A CSS color: `.hex("#1a1a1a")`, `.variable("accent")` or `.current`.
public struct CSSColor: Sendable, Hashable {
    let css: String

    public static let current = CSSColor(css: "currentColor")
    public static let transparent = CSSColor(css: "transparent")

    /// `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`.
    public static func hex(_ value: StaticString) -> CSSColor {
        let text = "\(value)"
        precondition(text.first == "#" && [4, 5, 7, 9].contains(text.count) && text.dropFirst().allSatisfy(\.isHexDigit), "not a hex color: \(text)")
        return CSSColor(css: text)
    }

    /// A custom property your stylesheet defines: `.variable("accent")` is `var(--accent)`.
    public static func variable(_ name: StaticString) -> CSSColor {
        let text = "\(name)"
        precondition(!text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }, "not a custom property name: \(text)")
        return CSSColor(css: "var(--\(text))")
    }
}

/// `padding`.
public struct Padding: StyleItem {
    public let css: String
    public init(_ length: Length) { css = "padding:\(length.css);" }
}

/// `margin`.
public struct Margin: StyleItem {
    public let css: String
    public init(_ length: Length) { css = "margin:\(length.css);" }
}

/// `gap`, between the items of a flex or grid container.
public struct Gap: StyleItem {
    public let css: String
    public init(_ length: Length) { css = "gap:\(length.css);" }
}

/// `border-radius`.
public struct CornerRadius: StyleItem {
    public let css: String
    public init(_ length: Length) { css = "border-radius:\(length.css);" }
}

/// A solid `border`.
public struct Border: StyleItem {
    public let css: String
    public init(_ width: Length = 1, _ color: CSSColor = .current) { css = "border:\(width.css) solid \(color.css);" }
}

/// The text `color`.
public struct Foreground: StyleItem {
    public let css: String
    public init(_ color: CSSColor) { css = "color:\(color.css);" }
}

/// `background-color`.
public struct Background: StyleItem {
    public let css: String
    public init(_ color: CSSColor) { css = "background-color:\(color.css);" }
}

/// `font-size`.
public struct FontSize: StyleItem {
    public let css: String
    public init(_ length: Length) { css = "font-size:\(length.css);" }
}

/// `font-weight`, from 1 to 1000.
public struct FontWeight: StyleItem {
    public let css: String
    public init(_ weight: Int) {
        precondition((1...1000).contains(weight), "font weight must be between 1 and 1000")
        css = "font-weight:\(weight);"
    }
}

public extension HTML where Tag: MarkupTrait.AllowsAttributes {
    /// Gives this element a ``Style``'s class and puts its rules in the page's stylesheet.
    func style(_ style: Style) -> LayoutModified<Self> {
        LayoutModified(content: self, rules: [style.rule], warnings: [])
    }
}

/// Generated stylesheets holding styles, after lightningcss; rendering the same page again
/// does not run the tool again.
enum ProcessedStyles {
    private static let cache = Mutex<[String: String]>([:])

    static func css(_ css: String, with tool: LightningCSS) throws -> String {
        let key = tool.targets + "\n" + css
        if let found = cache.withLock({ $0[key] }) { return found }
        let processed = String(decoding: try tool.transform(Data(css.utf8), name: "styles.css", as: "the generated stylesheet"), as: UTF8.self)
        cache.withLock { $0[key] = processed }
        return processed
    }
}
