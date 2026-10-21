import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

// MARK: - Route history fixtures

enum MovedRoute: Routable {
    case home
    case item(id: String)

    var location: RouteLocation {
        switch self {
        case .home: []
        case .item(let id): ["items", id]
        }
    }

    init?(location: RouteLocation) {
        if location.matches() { self = .home }
        else if let c = location.match("items", .slot) { self = .item(id: c[0]) }
        else { return nil }
    }

    static let history: [RouteChange] = [
        .renamed(from: "/old/:id") { .item(id: $0["id"]) },
        .removed("/gone", redirectTo: .home),
    ]
}

/// History entries that collide with current routes.
enum CollidingRoute: Routable {
    case home
    case about
    case item(id: String)

    var location: RouteLocation {
        switch self {
        case .home: []
        case .about: ["about"]
        case .item(let id): ["items", id]
        }
    }

    init?(location: RouteLocation) {
        if location.matches() { self = .home }
        else if location.matches("about") { self = .about }
        else if let c = location.match("items", .slot) { self = .item(id: c[0]) }
        else { return nil }
    }

    static let history: [RouteChange] = [
        .removed("/about", redirectTo: .home),
        .renamed(from: "/items/:id") { .item(id: $0["id"]) },
    ]
}

struct MovedPage<Route: Routable>: PrerenderedPage {
    let routes: [Route]
    var meta: PageMeta<Route> { PageMeta(title: "Page", description: "d") }
    var content: some HTML { Heading("Page") }
    static func routes(in site: Site<Route>) -> [Route] {
        if let r = [MovedRoute.home, .item(id: "1")] as? [Route] { return r }
        return [CollidingRoute.home, .about, .item(id: "1")] as! [Route]
    }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> MovedPage { MovedPage(routes: []) }
}

func historySite<Route: Routable>(_ type: Route.Type) -> Site<Route> {
    Site(
        name: "Moved", url: "https://moved.example", publisher: .organization(name: "Moved"),
        pages: [MovedPage<Route>.self], page: { _ in MovedPage<Route>.self },
        layout: TestLayout(), notFound: TestStatus2<Route>()
    )
}

struct TestStatus2<Route: Routable>: PageContent {
    var meta: PageMeta<Route> { .status(title: "Not found", description: "d") }
    var content: some HTML { Heading("Not found") }
}

func scratch() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "swift-astro-tests-\(UUID().uuidString)")
}

@Suite("Route history")
struct RouteHistoryTests {
    @Test func patternsMatchAndMapToCurrentRoutes() throws {
        let match = try #require(MovedRoute.historicalRedirect(for: ["old", "42"]))
        #expect(match.route == .item(id: "42"))
        #expect(MovedRoute.historicalRedirect(for: ["gone"])?.route == .home)
        #expect(MovedRoute.historicalRedirect(for: ["old"]) == nil)
    }

    @Test func buildWritesRedirectFileAndPages() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: historySite(MovedRoute.self), outputDirectory: out).build()
        #expect(report.redirects == [
            Redirect(from: "/old/:id", to: "/items/:id/", permanent: true),
            Redirect(from: "/gone", to: "/", permanent: true),
        ])
        let file = try String(contentsOf: out.appending(path: "_redirects"), encoding: .utf8)
        #expect(file.contains("/old/:id /items/:id/ 308\n/gone / 308\n"))
        let gone = try String(contentsOf: out.appending(path: "gone/index.html"), encoding: .utf8)
        #expect(gone.contains(#"<meta http-equiv="refresh" content="0; url=https://moved.example/">"#))
    }

    @Test func serverAnswersWith308() async {
        let server = SiteServer(site: historySite(MovedRoute.self))
        let renamed = await server.respond(method: "GET", path: "/old/42/")
        #expect(renamed.status == 308)
        #expect(renamed.header("Location") == "/items/42/")
        let removed = await server.respond(method: "GET", path: "/gone")
        #expect(removed.status == 308)
        #expect(removed.header("Location") == "/")
    }

    @Test func collisionsWithCurrentRoutesFailTheBuild() async throws {
        let error = await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: historySite(CollidingRoute.self), outputDirectory: scratch()).build()
        }
        #expect(error?.problems.sorted() == [
            "route history entry /about collides with the current route /about/",
            "route history entry /items/:id collides with the current route pattern /items/:id/",
        ])
    }

    @Test func chainsFlattenToOneHopAndLoopsFail() throws {
        let flat = try HistoryCheck.flatten([
            Redirect(from: "/a", to: "/b/", permanent: true),
            Redirect(from: "/b", to: "/c/", permanent: false),
        ])
        #expect(flat[0] == Redirect(from: "/a", to: "/c/", permanent: false))
        #expect(throws: SiteBuildError.self) {
            try HistoryCheck.flatten([Redirect(from: "/a", to: "/b", permanent: true), Redirect(from: "/b", to: "/a", permanent: true)])
        }
    }

    @Test func urlsMissingFromThePreviousSitemapWarn() async throws {
        let previous = scratch()
        try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: previous) }
        try Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://moved.example/</loc></url>
          <url><loc>https://moved.example/old/42/</loc></url>
          <url><loc>https://moved.example/vanished/</loc></url>
        </urlset>
        """.utf8).write(to: previous.appending(path: "sitemap.xml"))
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: historySite(MovedRoute.self), outputDirectory: out, previousSitemapDirectory: previous).build()
        #expect(report.warnings == ["/vanished/ was in the previous sitemap but no page, route history entry or redirect covers it; add a RouteChange"])
        // The old URL matched by a pattern gets its own redirect page for plain static hosts.
        let old = try String(contentsOf: out.appending(path: "old/42/index.html"), encoding: .utf8)
        #expect(old.contains("url=https://moved.example/items/42/"))
    }

    @Test func previousSitemapDefaultsToTheOutputDirectory() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let site = historySite(MovedRoute.self)
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let second = try await StaticBuilder(site: site, outputDirectory: out).build()
        #expect(second.warnings.isEmpty)
    }
}

@Suite("Typed fragments")
struct FragmentTests {
    @Test func headingsGetIdsAndAliasAnchors() async throws {
        let html = try await render(ConfigurablePage(), at: .home, in: makeTestSite(pages: [ConfigurablePage.self]))
        #expect(html.contains(#"<section><h2 id="install"><span id="setup"></span>Install</h2></section>"#))
    }

    @Test(arguments: [Fragment.install, .nowhere])
    func brokenFragmentFailsTheBuild(fragment: Fragment) async throws {
        try await ConfigurablePage.$config.withValue(.init(fragmentLink: fragment)) { try await fragmentBuild(fragment) }
    }

    func fragmentBuild(_ fragment: Fragment) async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let build = { _ = try await StaticBuilder(site: makeTestSite(pages: [ConfigurablePage.self]), outputDirectory: out).build() }
        if fragment == .install {
            try await build()
            let html = try String(contentsOf: out.appending(path: "index.html"), encoding: .utf8)
            #expect(html.contains(#"<a href="/#install">Jump</a>"#))
        } else {
            let error = await #expect(throws: SiteBuildError.self) { try await build() }
            #expect(error?.problems == ["/ links to /#nowhere, but that page has no heading with id nowhere"])
        }
    }

    @Test func duplicateIdsFailTheBuild() async throws {
        try await ConfigurablePage.$config.withValue(.init(duplicateAnchor: true)) { try await duplicateBuild() }
    }

    func duplicateBuild() async throws {
        let error = await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: makeTestSite(pages: [ConfigurablePage.self]), outputDirectory: scratch()).build()
        }
        #expect(error?.problems == ["/ has more than one heading with id install", "/ has more than one heading with id setup"])
    }
}

@Suite("Budgets")
struct BudgetTests {
    @Test func defaultsMatchTheDesign() {
        let budget = Budgets<TestRoute>.standard.budget(for: .home)
        #expect(budget.js == .kb(0) && budget.wasm == .kb(0))
        #expect(budget.html == .kb(60) && budget.css == .kb(30) && budget.images == .kb(500))
        #expect(budget.requests == 20 && budget.severity == .error)
    }

    @Test func buildRecordsPerRouteWeights() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: makeTestSite(), outputDirectory: out).build()
        let home = try #require(report.weights.first { $0.path == "/" })
        let file = try Data(contentsOf: out.appending(path: "index.html"))
        #expect(home.html.bytes > 0 && home.html.bytes <= file.count)
        #expect(home.contributors.first?.uncompressed == file.count)
        #expect(home.js == .kb(0) && home.requests == 1)
    }

    @Test(arguments: [Severity.error, .warning, .off])
    func overBudgetFollowsSeverity(severity: Severity) async throws {
        let tight = Budgets<TestRoute>(default: Budget(html: ByteSize(bytes: 10), severity: severity))
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let build = { try await StaticBuilder(site: makeTestSite(budgets: tight), outputDirectory: out).build() }
        switch severity {
        case .error:
            let error = await #expect(throws: SiteBuildError.self) { _ = try await build() }
            #expect(error?.problems.allSatisfy { $0.contains("of HTML, over its 10 B budget") } == true)
        case .warning:
            let report = try await build()
            #expect(report.warnings.count == 2)
        case .off:
            #expect(try await build().warnings.isEmpty)
        }
    }

    @Test func overridesNeedAReasonAndApplyPerRoute() async throws {
        let budgets = Budgets<TestRoute>(
            default: Budget(html: ByteSize(bytes: 10)),
            overrides: [
                .route(.home, html: .kb(10), reason: "Landing page"),
                .route(.item(id: "a b"), html: .kb(10), reason: "Item page"),
            ]
        )
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: makeTestSite(budgets: budgets), outputDirectory: out).build()
        await #expect(processExitsWith: .failure) {
            _ = Budgets<TestRoute>.Override.route(.home, js: .kb(5), reason: " ")
        }
    }
}
