import Foundation
import Synchronization

/// Per-render state that typed elements read: the current route (for `aria-current`),
/// the language (for dates), and a record of every route a `Link` points at.
final class RenderContext: Sendable {
    @TaskLocal static var current: RenderContext?

    let currentPath: String?
    let language: String
    /// The site's ``Site/basePath``, which every root-relative URL in the page starts with.
    let basePath: String
    /// The page's breadcrumb trail, when its meta asked for one.
    let breadcrumbs: [Breadcrumb]?
    private let linked = Mutex<[any Routable]>([])
    private let fragmentLinks = Mutex<[FragmentLink]>([])
    private let anchorIDs = Mutex<[String]>([])
    private let modelProblems = Mutex<[String]>([])
    private let usedIDs = Mutex<[String: Int]>([:])
    private let imageOrigins = Mutex<Set<String>>([])
    private let layout = Mutex<(rules: Set<LayoutRule>, warnings: [String])>(([], []))
    private let records = Mutex<[any Sendable]>([])
    /// The site's extensions, for `PageRendering.siteExtension(_:)`.
    let extensions: [any SiteExtension]
    let stage: Stage?
    /// The request an on-demand page answers; nil for prerendered pages, in development too.
    let request: RequestInfo?
    /// Finds what a path written as text points at; see `PageRendering.link(toPath:)`.
    let resolveLink: (@Sendable (String, RenderContext) -> String?)?
    private let headers = Mutex<[(String, String)]>([])
    private let uncacheable = Mutex(false)
    private let inlineScripts = Mutex<[PageScript]>([])
    private let shared = Mutex<[ObjectIdentifier: any Sendable]>([:])

    func addResponseHeader(_ name: String, _ value: String) {
        headers.withLock { $0.append((name, value)) }
    }

    var responseHeaders: [(String, String)] { headers.withLock { $0 } }

    func preventCaching() {
        uncacheable.withLock { $0 = true }
    }

    var isUncacheable: Bool { uncacheable.withLock { $0 } }

    /// Records an inline script the first time the page writes it; false after that.
    func addScript(_ script: PageScript) -> Bool {
        inlineScripts.withLock { scripts in
            guard !scripts.contains(script) else { return false }
            scripts.append(script)
            return true
        }
    }

    var scripts: [PageScript] { inlineScripts.withLock { $0 } }

    /// One value per type and page, made on first use.
    func sharedValue<T: Sendable>(_ type: T.Type, create: () -> T) -> T {
        shared.withLock { values in
            if let value = values[ObjectIdentifier(type)] as? T { return value }
            let value = create()
            values[ObjectIdentifier(type)] = value
            return value
        }
    }

    /// `base` the first time, then `base-2`, `base-3`… within one page.
    func uniqueID(_ base: String) -> String {
        usedIDs.withLock { ids in
            let count = (ids[base] ?? 0) + 1
            ids[base] = count
            return count == 1 ? base : "\(base)-\(count)"
        }
    }

    func recordImageOrigin(_ origin: String) {
        imageOrigins.withLock { _ = $0.insert(origin) }
    }

    var remoteImageOrigins: Set<String> {
        imageOrigins.withLock { $0 }
    }

    /// Rules behind the layout classes the page uses, and layout warnings such as a fixed
    /// width too wide to reflow at 320 px.
    func recordLayout(_ rules: [LayoutRule], warnings: [String] = []) {
        layout.withLock {
            $0.rules.formUnion(rules)
            $0.warnings += warnings
        }
    }

    var layoutRules: Set<LayoutRule> {
        layout.withLock { $0.rules }
    }

    var layoutWarnings: [String] {
        layout.withLock { $0.warnings }
    }

    /// True while rendering the content of a `Link` or `ExternalLink`.
    @TaskLocal static var insideLink: String?

    func contentModel(_ problem: String) {
        modelProblems.withLock { $0.append(problem) }
    }

    var contentModelProblems: [String] {
        modelProblems.withLock { $0 }
    }

    init(currentPath: String?, language: String, basePath: String = "", breadcrumbs: [Breadcrumb]? = nil, extensions: [any SiteExtension] = [], stage: Stage? = nil, request: RequestInfo? = nil, resolveLink: (@Sendable (String, RenderContext) -> String?)? = nil) {
        self.currentPath = currentPath
        self.language = language
        self.basePath = basePath
        self.breadcrumbs = breadcrumbs
        self.extensions = extensions
        self.stage = stage
        self.request = request
        self.resolveLink = resolveLink
    }

    /// The URL path for a path relative to the site's root; see ``Site/href(_:)``.
    func href(_ path: String) -> String {
        basePath + path
    }

    func record(_ value: any Sendable) {
        records.withLock { $0.append(value) }
    }

    var recorded: [any Sendable] {
        records.withLock { $0 }
    }

    func record(_ route: any Routable) {
        linked.withLock { $0.append(route) }
    }

    var linkedRoutes: [any Routable] {
        linked.withLock { $0 }
    }

    func record(_ route: any Routable, anchor: some AnchorID) {
        fragmentLinks.withLock { $0.append(FragmentLink(route: route, anchor: anchor)) }
    }

    var linkedFragments: [FragmentLink] {
        fragmentLinks.withLock { $0 }
    }

    func recordAnchor(_ id: String) {
        anchorIDs.withLock { $0.append(id) }
    }

    var anchors: [String] {
        anchorIDs.withLock { $0 }
    }
}

/// Heading levels come from nesting: a sectioning element's headings sit one level below
/// the nearest heading already written around it, so a page's first heading is `h1`
/// whether or not it is inside an `Article`, and sections after it start at `h2`.
final class Outline: Sendable {
    @TaskLocal static var current = Outline(level: 1)

    let level: Int
    /// The enclosing outline when this one did not go deeper, so a heading here also
    /// counts as the parent's heading.
    private let sameLevelParent: Outline?
    private let sawHeading = Mutex(false)

    init(level: Int, sameLevelParent: Outline? = nil) {
        self.level = level
        self.sameLevelParent = sameLevelParent
    }

    func markHeading() {
        sawHeading.withLock { $0 = true }
        sameLevelParent?.markHeading()
    }

    func child() -> Outline {
        sawHeading.withLock { $0 } ? Outline(level: min(6, level + 1)) : Outline(level: level, sameLevelParent: self)
    }
}
