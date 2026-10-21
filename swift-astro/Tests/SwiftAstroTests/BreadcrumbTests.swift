import Foundation
import Synchronization
@testable import SwiftAstro
import SwiftAstroTesting
import Testing

/// A docs-shaped route tree: `/docs/:section/:slug/` under `/docs/:section/` under `/docs/`.
enum DocRoute: Routable {
    case home
    case docs
    case section(String)
    case page(section: String, slug: String)
    case blog
    case post(slug: String)
    case cycleA
    case cycleB

    var location: RouteLocation {
        switch self {
        case .home: []
        case .docs: ["docs"]
        case .section(let s): ["docs", s]
        case .page(let s, let slug): ["docs", s, slug]
        case .blog: ["blog"]
        case .post(let slug): ["posts", slug]
        case .cycleA: ["a"]
        case .cycleB: ["b"]
        }
    }

    init?(location: RouteLocation) {
        if location.matches() { self = .home }
        else if location.matches("docs") { self = .docs }
        else if let c = location.match("docs", .slot) { self = .section(c[0]) }
        else if let c = location.match("docs", .slot, .slot) { self = .page(section: c[0], slug: c[1]) }
        else if location.matches("blog") { self = .blog }
        else if let c = location.match("posts", .slot) { self = .post(slug: c[0]) }
        else if location.matches("a") { self = .cycleA }
        else if location.matches("b") { self = .cycleB }
        else { return nil }
    }

    /// Posts live at /posts/…, but their parent is the blog page.
    var parent: DocRoute? {
        switch self {
        case .post: .blog
        case .cycleA: .cycleB
        case .cycleB: .cycleA
        default: pathParent
        }
    }
}

final class LoadCounter: Sendable {
    private let counts = Mutex<[String: Int]>([:])
    func count(_ route: DocRoute) { counts.withLock { $0[route.path, default: 0] += 1 } }
    subscript(_ route: DocRoute) -> Int { counts.withLock { $0[route.path] ?? 0 } }
}

struct DocPage: PrerenderedPage {
    @TaskLocal static var optIn = true
    @TaskLocal static var counter: LoadCounter?
    let route: DocRoute

    var meta: PageMeta<DocRoute> {
        typealias Meta = PageMeta<DocRoute>
        var meta: Meta = switch route {
        case .home: Meta(title: "Swift Astro documentation", description: "d").breadcrumbTitle("Home")
        case .docs: Meta(title: "Docs", description: "d")
        case .section(let s): Meta(title: "Everything about \(s)", description: "d").breadcrumbTitle(s.capitalized)
        case .page(_, let slug): Meta(title: "Install & <run>", description: slug)
        case .blog: Meta(title: "Blog", description: "d")
        case .post(let slug): Meta(title: "Post \(slug)", description: "d")
        case .cycleA, .cycleB: Meta(title: "Cycle", description: "d")
        }
        if Self.optIn { meta = meta.breadcrumbs() }
        return meta
    }

    var content: some HTML {
        Breadcrumbs()
        Heading(meta.title)
    }

    static func routes(in site: Site<DocRoute>) -> [DocRoute] {
        [.home, .docs, .section("guides"), .page(section: "guides", slug: "install"), .page(section: "guides", slug: "deploy"),
         .page(section: "guides", slug: "test"), .blog, .post(slug: "hi")]
    }

    static func load(_ route: DocRoute, in context: PrerenderContext<DocRoute>) throws -> DocPage {
        counter?.count(route)
        if case .section("ghost") = route { throw PageError.notFound }
        return DocPage(route: route)
    }
}

struct DocStatus: PageContent {
    var meta: PageMeta<DocRoute> { .status(title: "Not found", description: "d") }
    var content: some HTML { Heading("Not found") }
}

func docSite() -> Site<DocRoute> {
    Site(
        name: "Docs", url: "https://docs.example", publisher: .organization(name: "Docs"),
        pages: [DocPage.self], page: { _ in DocPage.self },
        layout: TestLayout2(), notFound: DocStatus()
    )
}

struct TestLayout2: SiteLayout {
    var pageHeader: some HTML { EmptyHTML() }
    var pageFooter: some HTML { EmptyHTML() }
}

@Suite("Breadcrumbs")
struct BreadcrumbTests {
    @Test func parentsComeFromThePathByDefault() {
        let install = DocRoute.page(section: "guides", slug: "install")
        #expect(install.parent == .section("guides"))
        #expect(DocRoute.section("guides").parent == .docs)
        #expect(DocRoute.docs.parent == .home)
        #expect(DocRoute.home.parent == nil)
        #expect(install.ancestors == [.home, .docs, .section("guides")])
    }

    @Test func aRouteCanNameItsOwnParent() {
        #expect(DocRoute.post(slug: "hi").pathParent == .home)
        #expect(DocRoute.post(slug: "hi").ancestors == [.home, .blog])
    }

    @Test func aParentCycleStops() {
        #expect(DocRoute.cycleA.ancestors == [.cycleB])
    }

    @Test func trailRendersWithShortTitlesAndCurrentPage() async throws {
        let html = try await render(DocRoute.page(section: "guides", slug: "install"), in: docSite())
        #expect(html.contains(#"<nav aria-label="Breadcrumb"><ol class="breadcrumbs"><li><a href="/">Home</a></li><li><a href="/docs/">Docs</a></li><li><a href="/docs/guides/">Guides</a></li><li><a href="/docs/guides/install/" aria-current="page">Install &amp; &lt;run&gt;</a></li></ol></nav>"#))
    }

    @Test func jsonLDHasAValidBreadcrumbList() async throws {
        let html = try await render(DocRoute.page(section: "guides", slug: "install"), in: docSite())
        let report = SchemaOrgValidator.validate(html: html)
        #expect(report.errors.isEmpty, "\(report.errors)")
        #expect(report.types.contains("BreadcrumbList"))
        #expect(html.contains(#""breadcrumb":{"@id":"https://docs.example/docs/guides/install/#breadcrumb"}"#))
        #expect(html.contains(#"{"@type":"ListItem","position":3,"name":"Guides","item":"https://docs.example/docs/guides/"}"#))
        #expect(html.contains(#"{"@type":"ListItem","position":4,"name":"Install \u0026 \u003crun\u003e","item":"https://docs.example/docs/guides/install/"}"#))
    }

    @Test func missingAncestorsAreLeftOut() async throws {
        let html = try await render(DocRoute.page(section: "ghost", slug: "x"), in: docSite())
        #expect(html.contains(#"<li><a href="/docs/">Docs</a></li><li><a href="/docs/ghost/x/" aria-current="page">"#))
    }

    @Test func customParentShowsInTheTrail() async throws {
        let html = try await render(DocRoute.post(slug: "hi"), in: docSite())
        #expect(html.contains(#"<li><a href="/">Home</a></li><li><a href="/blog/">Blog</a></li><li><a href="/posts/hi/" aria-current="page">Post hi</a></li>"#))
    }

    @Test func nothingWithoutOptInOrOnTheRoot() async throws {
        let plain = try await DocPage.$optIn.withValue(false) {
            try await render(DocRoute.docs, in: docSite())
        }
        #expect(!plain.contains("Breadcrumb"))
        let root = try await render(DocRoute.home, in: docSite())
        #expect(!root.contains("Breadcrumb"))
    }

    @Test func staticBuildLoadsEachAncestorOnce() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let counter = LoadCounter()
        try await DocPage.$counter.withValue(counter) {
            _ = try await StaticBuilder(site: docSite(), outputDirectory: out).build()
        }
        // Once for its own page, once (cached) for the trails of the pages below it.
        #expect(counter[.docs] == 2)
        #expect(counter[.section("guides")] == 2)
        let page = try String(contentsOf: out.appending(path: "docs/guides/deploy/index.html"), encoding: .utf8)
        #expect(page.contains(#"<a href="/docs/guides/">Guides</a>"#))
    }
}
