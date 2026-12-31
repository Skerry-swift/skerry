import Foundation
import Synchronization

// The stylesheet the layout primitives write into (DESIGN.md, Layout primitives: "The
// primitives emit classes into the generated stylesheet, never inline `style` attributes").
// Each primitive records the CSS rules behind its classes while the page renders; the page
// then links one stylesheet holding exactly the rules it used. The file is named by its
// content hash, so pages that use the same primitives share one cached file, and the rules
// sit in a low-priority `@layer`, so the site's own CSS always wins.

/// One CSS rule behind a layout class.
struct LayoutRule: Sendable, Hashable {
    /// Rules are written in this order, so later groups override earlier ones at equal
    /// specificity: display, then sizes and padding shorthands, then edges, then container
    /// queries.
    enum Order: Int, Sendable, Comparable {
        case base, shorthand, edge, query

        static func < (a: Order, b: Order) -> Bool { a.rawValue < b.rawValue }
    }

    let className: String
    let css: String
    let order: Order

    init(_ className: String, _ css: String, order: Order = .base) {
        self.className = className
        self.css = css
        self.order = order
    }

    static let viewTransitions = LayoutRule("sk-view-transitions", "@media (prefers-reduced-motion:no-preference){@view-transition{navigation:auto}}")
}

/// The layout stylesheet for one set of rules, served at `/_skerry/layout.<hash>.css`.
public struct GeneratedStylesheet: Sendable, Hashable {
    public let href: String
    /// `sha256-…` for the `integrity` attribute.
    public let integrity: String
    public let css: String
    public let contentHash: String

    init(rules: Set<LayoutRule>) {
        let sorted = rules.sorted { ($0.order, $0.className, $0.css) < ($1.order, $1.className, $1.css) }
        css = "/* Skerry layout primitives, generated */\n@layer skerry.layout {\n"
            + sorted.map { "  " + $0.css + "\n" }.joined() + "}\n"
        let bytes = Array(css.utf8)
        contentHash = String(SHA256.hex(bytes).prefix(10))
        integrity = "sha256-" + SHA256.base64(bytes)
        href = "/_skerry/layout." + contentHash + ".css"
    }

    /// Every layout stylesheet this process has rendered, so the server can answer requests
    /// for on-demand pages' stylesheets. Content-addressed, so sites never collide.
    private static let registry = Mutex<[String: GeneratedStylesheet]>([:])

    static func register(_ sheet: GeneratedStylesheet) {
        registry.withLock { $0[sheet.href] = sheet }
    }

    /// The stylesheet served at `href`, if a rendered page linked it.
    public static func registered(_ href: String) -> GeneratedStylesheet? {
        registry.withLock { $0[href] }
    }
}

extension RenderContext {
    /// The placeholder `Page` writes in `<head>`; the renderer swaps it for the layout
    /// stylesheet's `<link>`, or removes it, once the body has rendered.
    static let layoutStylesheetPlaceholder = "<!--skerry:layout-->"

    /// Links the page's layout stylesheet in place of the placeholder and turns on
    /// `viewport-fit=cover` when a primitive reads the safe area.
    func finishLayout(_ html: String) -> (html: String, stylesheet: GeneratedStylesheet?) {
        let rules = layoutRules
        guard !rules.isEmpty else {
            return (html.replacingOccurrences(of: Self.layoutStylesheetPlaceholder, with: ""), nil)
        }
        let sheet = GeneratedStylesheet(rules: rules)
        GeneratedStylesheet.register(sheet)
        let link = "<link rel=\"stylesheet\" href=\"\(href(sheet.href))\" integrity=\"\(sheet.integrity)\" crossorigin=\"anonymous\">"
        var result = html.replacingOccurrences(of: Self.layoutStylesheetPlaceholder, with: link)
        // `env(safe-area-inset-*)` is zero unless the page extends under the device's notch.
        if rules.contains(where: { $0.css.contains("safe-area-inset") }) {
            result = result.replacingOccurrences(of: "content=\"width=device-width, initial-scale=1\"", with: "content=\"width=device-width, initial-scale=1, viewport-fit=cover\"")
        }
        return (result, sheet)
    }
}
