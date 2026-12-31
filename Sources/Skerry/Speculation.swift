import Foundation
import SkerryShared

/// Tells the browser which of the site's pages to fetch, or render, before the reader opens
/// them (DESIGN.md, Prefetching and prerendering), as speculation rules in a file named by
/// the `Speculation-Rules` header, so no inline script is needed. Browsers without support
/// ignore it. Set ``Site/speculation`` to turn it on.
///
///     site.speculation = Speculation(prerender: [.about], never: [.signOut])
public struct Speculation<Route: Routable>: Sendable {
    /// How soon a browser acts on a link: on pointer down, on hover, or as soon as it can.
    public enum Eagerness: String, Sendable {
        case conservative, moderate, eager
    }

    /// When every page on the site is fetched ahead; nil fetches none.
    public var prefetch: Eagerness?
    /// Pages rendered ahead, which run their scripts before anyone sees them.
    public var prerender: [Route]
    public var prerenderEagerness: Eagerness
    /// Pages that must not be requested until the reader opens them, such as sign-out.
    public var never: [Route]

    public init(prefetch: Eagerness? = .moderate, prerender: [Route] = [], prerenderEagerness: Eagerness = .moderate, never: [Route] = []) {
        self.prefetch = prefetch
        self.prerender = prerender
        self.prerenderEagerness = prerenderEagerness
        self.never = never
    }
}

/// The rules file of one site.
struct SpeculationFile: Sendable {
    let href: String
    let json: String

    static let contentType = "application/speculationrules+json"

    /// A path as a URL pattern that matches only itself.
    private static func pattern(_ path: String) -> String {
        var out = ""
        for character in path {
            if "\\*?+(){}:".contains(character) { out += "\\" }
            out.append(character)
        }
        return out
    }

    init?<Route: Routable>(site: Site<Route>) {
        guard let speculation = site.speculation else { return nil }
        let never = speculation.never.map { Self.pattern(site.href($0.path)) }
        var rules: [String: Any] = [:]
        if let eagerness = speculation.prefetch {
            // Skerry's own files and endpoints are not pages.
            let excluded = [Self.pattern(site.href("/_skerry/")) + "*"] + never
            rules["prefetch"] = [[
                "eagerness": eagerness.rawValue,
                "where": ["and": [["href_matches": Self.pattern(site.href("/")) + "*"], ["not": ["href_matches": excluded]]]],
            ] as [String: Any]]
        }
        let prerender = speculation.prerender.map { Self.pattern(site.href($0.path)) }.filter { !never.contains($0) }
        if !prerender.isEmpty {
            rules["prerender"] = [["eagerness": speculation.prerenderEagerness.rawValue, "where": ["href_matches": prerender]] as [String: Any]]
        }
        guard !rules.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        json = String(decoding: data, as: UTF8.self)
        href = "/_skerry/speculation." + SHA256.hex(Array(data)).prefix(10) + ".json"
    }
}

extension Site {
    var speculationFile: SpeculationFile? { SpeculationFile(site: self) }

    /// The header that names the rules file, on every page.
    var speculationHeaders: [(String, String)] {
        speculationFile.map { [("Speculation-Rules", "\"\(href($0.href))\"")] } ?? []
    }
}
