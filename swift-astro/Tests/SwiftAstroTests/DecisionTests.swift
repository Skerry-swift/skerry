import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

// MARK: - Decision 3: per-page Anchors

enum FragmentChoice: Sendable {
    case none, ownAnchor, wrongPage, siteWideAlias, missingHeading
}

struct AnchoredPage: PrerenderedPage {
    enum Anchors: String, PageAnchor {
        case intro
        case setup
        case faq

        var aliases: [String] { self == .setup ? ["install"] : [] }
    }

    @TaskLocal static var choice = FragmentChoice.none

    var meta: PageMeta<TestRoute> { PageMeta(title: "Anchored", description: "d") }
    var content: some HTML {
        Heading("Intro", id: Anchors.intro)
        Section { Heading("Setup", id: Anchors.setup) }
        switch Self.choice {
        case .none: EmptyHTML()
        case .ownAnchor: Link<TestRoute, _>(to: .home, fragment: Anchors.setup) { "Setup" }
        case .wrongPage: Link<TestRoute, _>(to: .item(id: "a b"), fragment: Anchors.intro) { "Intro" }
        case .siteWideAlias: Link<TestRoute, _>(to: .home, fragment: Fragment("install")) { "Install" }
        case .missingHeading: Link<TestRoute, _>(to: .home, fragment: Anchors.faq) { "FAQ" }
        }
    }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> AnchoredPage { AnchoredPage() }
}

struct ItemPage: PrerenderedPage {
    var meta: PageMeta<TestRoute> { PageMeta(title: "Item", description: "d") }
    var content: some HTML { Heading("Intro", id: Fragment("intro")) }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.item(id: "a b")] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> ItemPage { ItemPage() }
}

/// Throws a redirect, for decision 8.
struct RedirectingPage: PrerenderedPage {
    @TaskLocal static var permanent = true
    var meta: PageMeta<TestRoute> { PageMeta(title: "r", description: "d") }
    var content: some HTML { EmptyHTML() }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.missing] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) throws -> RedirectingPage {
        throw PageError.redirect(to: TestRoute.home, permanent: permanent)
    }
}

/// On-demand, for the page-kind checks and the prebuilt server.
struct LivePage: OnDemandPage {
    let agent: String
    var meta: PageMeta<TestRoute> { PageMeta(title: "Live", description: "d") }
    var content: some HTML { p { agent } }
    static func load(_ route: TestRoute, in context: RequestContext<TestRoute>) -> LivePage {
        LivePage(agent: context.request.header("user-agent") ?? "none")
    }
}

func decisionSite(liveIsPrerendered: Bool = false) -> Site<TestRoute> {
    Site(
        name: "Decisions", url: "https://decisions.example", publisher: .organization(name: "D"),
        pages: [AnchoredPage.self, ItemPage.self, RedirectingPage.self, LivePage.self],
        page: { route in
            switch route {
            case .home: AnchoredPage.self
            case .item: ItemPage.self
            case .missing: RedirectingPage.self
            case .live: liveIsPrerendered ? ItemPage.self : LivePage.self
            }
        },
        layout: TestLayout(), notFound: TestStatus()
    )
}

@Suite("Per-page anchors (decision 3)")
struct PageAnchorTests {
    func build(_ choice: FragmentChoice) async throws -> BuildReport {
        try await AnchoredPage.$choice.withValue(choice) {
            try await StaticBuilder(site: decisionSite(), outputDirectory: scratch()).build()
        }
    }

    @Test func ownAnchorsRenderAndLink() async throws {
        let html = try await AnchoredPage.$choice.withValue(.ownAnchor) {
            try await render(TestRoute.home, in: decisionSite())
        }
        #expect(html.contains(#"<h1 id="intro">Intro</h1>"#))
        #expect(html.contains(#"<h2 id="setup"><span id="install"></span>Setup</h2>"#))
        #expect(html.contains(#"<a href="/#setup">Setup</a>"#))
        _ = try await build(.ownAnchor)
    }

    @Test func anchorOfAnotherPageTypeFailsTheBuild() async throws {
        // ItemPage has a heading with id "intro" too, but the link named AnchoredPage's.
        let error = await #expect(throws: SiteBuildError.self) { _ = try await build(.wrongPage) }
        #expect(error?.problems == ["/ links to /items/a%20b/#intro with SwiftAstroTests.AnchoredPage.Anchors, but /items/a%20b/ renders with ItemPage, whose anchors are SwiftAstroShared.NoAnchors"])
    }

    @Test func declaredButUnrenderedAnchorFailsTheBuild() async throws {
        let error = await #expect(throws: SiteBuildError.self) { _ = try await build(.missingHeading) }
        #expect(error?.problems == ["/ links to /#faq, but that page has no heading with id faq"])
    }

    @Test func siteWideFragmentMatchesAnAlias() async throws {
        _ = try await build(.siteWideAlias)
    }

    @Test func checkEveryRouteRunsTheSameCheck() async throws {
        await #expect(throws: SiteBuildError.self) {
            try await AnchoredPage.$choice.withValue(.wrongPage) { try await checkEveryRoute(decisionSite()) }
        }
    }
}

@Suite("Prerendered and on-demand pages (decision 4)")
struct PageKindTests {
    @Test func onDemandPageSeesTheRequest() async throws {
        let html = try await render(TestRoute.live, in: decisionSite(), request: RequestInfo(method: "GET", headers: ["User-Agent": "probe"]))
        #expect(html.contains("<p>probe</p>"))
    }

    @Test func thePageKindDecidesTheRenderingMode() async throws {
        // The same route becomes prerendered when the site routes it to a PrerenderedPage:
        // there is no second declaration to disagree with.
        let site = decisionSite(liveIsPrerendered: true)
        #expect(site.rendering(of: .live) == .prerender)
        let response = await SiteServer(site: site).respond(method: "GET", path: "/live/")
        #expect(response.header("Cache-Control") == "public, max-age=0, must-revalidate")
        #expect(await SiteServer(site: decisionSite()).respond(method: "GET", path: "/live/").header("Cache-Control") == "private, no-cache")
    }

    @Test func onDemandRoutesAreNotPrerendered() async throws {
        let report = try await StaticBuilder(site: decisionSite(), outputDirectory: scratch()).build()
        #expect(!report.pages.contains("/live/"))
    }
}

@Suite("Production serves dist/ (decision 6)")
struct PrebuiltServerTests {
    @Test func prerenderedRoutesComeFromTheBuiltFiles() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let site = decisionSite()
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let server = try SiteServer(site: site, prebuilt: out)

        let built = try Data(contentsOf: out.appending(path: "index.html"))
        let first = await server.respond(method: "GET", path: "/")
        #expect(first.status == 200 && first.body == built)
        let etag = try #require(first.header("ETag"))
        #expect(await server.respond(method: "GET", path: "/", headers: ["If-None-Match": etag]).status == 304)

        // Prove it is the file, not a render: change the file and the response follows.
        try Data("<!DOCTYPE html><p>edited</p>".utf8).write(to: out.appending(path: "index.html"))
        let edited = await server.respond(method: "GET", path: "/")
        #expect(String(decoding: edited.body, as: UTF8.self) == "<!DOCTYPE html><p>edited</p>")

        // On-demand routes still render per request.
        let live = await server.respond(method: "GET", path: "/live/", headers: ["User-Agent": "prod"])
        #expect(String(decoding: live.body, as: UTF8.self).contains("<p>prod</p>"))

        // Not-found and plumbing come from dist too.
        let missing = await server.respond(method: "GET", path: "/nope/")
        let notFoundFile = try Data(contentsOf: out.appending(path: "404.html"))
        #expect(missing.status == 404 && missing.body == notFoundFile)
        let robots = await server.respond(method: "GET", path: "/robots.txt")
        let robotsFile = try Data(contentsOf: out.appending(path: "robots.txt"))
        #expect(robots.body == robotsFile)
    }

    @Test func refusesADirectoryWithoutABuild() {
        #expect(throws: SiteBuildError.self) { try SiteServer(site: decisionSite(), prebuilt: scratch()) }
    }

    @Test func developmentServerRendersEveryRoute() async throws {
        let server = SiteServer(site: decisionSite())
        #expect(!server.servesPrebuilt)
        let home = await server.respond(method: "GET", path: "/")
        #expect(String(decoding: home.body, as: UTF8.self).contains(#"<h1 id="intro">Intro</h1>"#))
    }
}

@Suite("Brotli budgets (decision 7)")
struct CompressionTests {
    static let html = Data(String(repeating: "<article><h2>Typed routes</h2><p>Links take a route case, never a string.</p></article>\n", count: 40).utf8)

    @Test func everyMethodCompresses() {
        for method in [CompressionMethod.brotliBinary, .appleBrotli, .zlib] {
            let (sizes, used) = ByteMeasure.compressedSizes([Self.html, Data()], method: method)
            #expect(sizes[0] > 0 && sizes[0] < Self.html.count / 5, "\(used)")
            #expect(sizes[1] <= 20)
        }
    }

    @Test func inProcessEstimateIsTheDefault() {
        let (_, method) = ByteMeasure.compressedSizes([Self.html])
        // The default is the in-process estimate: Apple brotli, or zlib where it is missing.
        #if canImport(Compression)
        #expect(method == .appleBrotli)
        #else
        #expect(method == .zlib)
        #endif
        #expect(method == ByteMeasure.defaultMethod)
    }

    @Test func brotliBeatsZlibOnHTML() {
        let (sizes, method) = ByteMeasure.compressedSizes([Self.html])
        let zlib = ByteMeasure.compressedSizes([Self.html], method: .zlib).sizes[0]
        if method == .zlib {
            // Linux without the brotli package: zlib is the measurement, as decided.
            #expect(sizes[0] == zlib)
        } else {
            #expect(sizes[0] < zlib)
        }
    }

    @Test func buildReportsTheMethod() async throws {
        let report = try await StaticBuilder(site: makeTestSite(), outputDirectory: scratch()).build()
        #expect(report.compression == ByteMeasure.defaultMethod)
    }
}

@Suite("Redirect codes (decision 8)")
struct RedirectCodeTests {
    @Test(arguments: [true, false])
    func pageRedirectsUse308And307(permanent: Bool) async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await RedirectingPage.$permanent.withValue(permanent) {
            let report = try await StaticBuilder(site: decisionSite(), outputDirectory: out).build()
            #expect(report.redirects.contains(Redirect(from: "/missing/", to: "/", permanent: permanent)))
            let file = try String(contentsOf: out.appending(path: "_redirects"), encoding: .utf8)
            #expect(file.contains("/missing/ / \(permanent ? 308 : 307)\n"))
            let response = await SiteServer(site: decisionSite()).respond(method: "GET", path: "/missing/")
            #expect(response.status == (permanent ? 308 : 307))
            #expect(response.header("Location") == "/")
        }
    }

    @Test func historyUses308OnTheServerAndInTheRedirectFile() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: historySite(MovedRoute.self), outputDirectory: out).build()
        let file = try String(contentsOf: out.appending(path: "_redirects"), encoding: .utf8)
        #expect(!file.contains(" 301") && !file.contains(" 302"))
        let response = await SiteServer(site: historySite(MovedRoute.self)).respond(method: "GET", path: "/gone")
        #expect(response.status == 308)
    }
}
