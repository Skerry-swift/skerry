import Foundation
@testable import SwiftAstro
import Testing

func redirectSite(_ redirects: [SiteRedirect<TestRoute>], site: Site<TestRoute> = makeTestSite()) -> Site<TestRoute> {
    var site = site
    site.redirects = redirects
    return site
}

@Suite("Site(redirects:)")
struct SiteRedirectTests {
    static let standard: [SiteRedirect<TestRoute>] = [
        .permanent("/go/item", to: .item(id: "a b")),
        .temporary("/sale", to: .home),
        .permanent("/old-items/:id", to: { .item(id: $0["id"]) }),
        .external("/chat", to: "https://chat.example.com/invite?ref=site"),
    ]

    @Test func serverAnswers308And307() async {
        let server = SiteServer(site: redirectSite(Self.standard))
        let permanent = await server.respond(method: "GET", path: "/go/item")
        #expect(permanent.status == 308)
        #expect(permanent.header("Location") == "/items/a%20b/")
        #expect(permanent.header("Cache-Control") == "public, max-age=3600")
        let temporary = await server.respond(method: "GET", path: "/sale/")
        #expect(temporary.status == 307)
        #expect(temporary.header("Location") == "/")
        #expect(temporary.header("Cache-Control") == "no-cache")
        let pattern = await server.respond(method: "GET", path: "/old-items/a%20b")
        #expect(pattern.status == 308 && pattern.header("Location") == "/items/a%20b/")
        let external = await server.respond(method: "GET", path: "/chat")
        #expect(external.status == 307 && external.header("Location") == "https://chat.example.com/invite?ref=site")
        #expect(await server.respond(method: "GET", path: "/nowhere/").status == 404)
    }

    @Test func buildWritesRedirectFileAndMetaPages() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: redirectSite(Self.standard), outputDirectory: out).build()
        #expect(report.redirects.contains(Redirect(from: "/sale", to: "/", permanent: false)))
        let file = try String(contentsOf: out.appending(path: "_redirects"), encoding: .utf8)
        #expect(file.contains("/go/item /items/a%20b/ 308\n"))
        #expect(file.contains("/sale / 307\n"))
        #expect(file.contains("/old-items/:id /items/:id/ 308\n"))
        #expect(file.contains("/chat https://chat.example.com/invite?ref=site 307\n"))
        // Plain static hosts: a meta-refresh page for each literal path, none for patterns.
        let page = try String(contentsOf: out.appending(path: "go/item/index.html"), encoding: .utf8)
        #expect(page.contains(#"content="0; url=https://test.example/items/a%20b/""#))
        let external = try String(contentsOf: out.appending(path: "chat/index.html"), encoding: .utf8)
        #expect(external.contains(#"url=https://chat.example.com/invite?ref=site""#))
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "old-items").path))
    }

    @Test func prebuiltServerAnswersRedirectsToo() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let site = redirectSite(Self.standard)
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let response = await (try SiteServer(site: site, prebuilt: out)).respond(method: "GET", path: "/go/item/")
        #expect(response.status == 308 && response.header("Location") == "/items/a%20b/")
    }

    @Test func chainsThroughPageRedirectsAreFlattened() async throws {
        // /promo goes to /missing/, whose page redirects (308) to /.
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: redirectSite([.permanent("/promo", to: .missing)], site: decisionSite()), outputDirectory: out).build()
        #expect(report.redirects.contains(Redirect(from: "/promo", to: "/", permanent: true)))
    }

    @Test(arguments: [
        ([SiteRedirect<TestRoute>.permanent("/items/x", to: .home)], "redirect /items/x shadows the current route /items/x/"),
        ([.permanent("/items/:id", to: { _ in .home })], "redirect /items/:id shadows the current route pattern /items/:id/"),
        ([.permanent("/a", to: .home), .temporary("/a/", to: .home)], "redirect /a is declared twice (in Site(redirects:) or route history)"),
        ([.permanent("/lost", to: .missing)], "redirect /lost goes to /missing/, which no page builds"),
    ])
    func buildErrors(redirects: [SiteRedirect<TestRoute>], message: String) async throws {
        let error = await #expect(throws: SiteBuildError.self) {
            _ = try await StaticBuilder(site: redirectSite(redirects), outputDirectory: scratch()).build()
        }
        #expect(error?.problems.contains(message) == true, "\(error?.problems ?? [])")
        let problems = try await validateRouteHistory(redirectSite(redirects))
        #expect(problems.contains(message))
    }

    @Test func collidesWithRouteHistory() async throws {
        var site = historySite(MovedRoute.self)
        site.redirects = [.permanent("/gone", to: .home)]
        let problems = try await validateRouteHistory(site)
        #expect(problems == ["redirect /gone is declared twice (in Site(redirects:) or route history)"])
    }

    @Test func previousSitemapURLsCoveredByAPatternGetAPage() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let previous = scratch()
        defer { try? FileManager.default.removeItem(at: previous) }
        try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: true)
        try Data("<urlset><url><loc>https://test.example/old-items/7/</loc></url></urlset>".utf8).write(to: previous.appending(path: "sitemap.xml"))
        let site = redirectSite(Self.standard)
        let report = try await StaticBuilder(site: site, outputDirectory: out, previousSitemapDirectory: previous).build()
        #expect(report.warnings.isEmpty, "\(report.warnings)")
        let page = try String(contentsOf: out.appending(path: "old-items/7/index.html"), encoding: .utf8)
        #expect(page.contains("url=https://test.example/items/7/"))
    }
}
