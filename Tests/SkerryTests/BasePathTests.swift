import Foundation
@testable import Skerry
import Testing

/// A site hosted under a path, as GitHub Pages serves a project site.
func basePathSite() -> Site<TestRoute> {
    var site = redirectSite([
        .permanent("/go/item", to: .item(id: "a b")),
        .external("/chat", to: "https://chat.example.com/invite"),
    ], site: makeTestSite(robots: Robots.allowAll.disallow(.missing), url: "https://user.github.io/repo/"))
    let css = PublicAsset(source: "styles.css", contents: Data("body{}".utf8))
    site.stylesheets = [css]
    site.assets = [css]
    return site
}

@Suite("Sites hosted under a base path")
struct BasePathTests {
    @Test func basePathComesFromTheSiteURL() {
        let site = basePathSite()
        #expect(site.baseURL == "https://user.github.io/repo")
        #expect(site.basePath == "/repo")
        #expect(site.href("/items/x/") == "/repo/items/x/")
        #expect(site.url(for: .home) == "https://user.github.io/repo/")
        #expect(makeTestSite().basePath == "")
        #expect(makeTestSite().href("/") == "/")
    }

    @Test func pagesLinkUnderTheBasePath() async throws {
        let site = basePathSite()
        guard case .page(let page) = try await SiteRenderer(site: site).render(.home) else {
            Issue.record("home did not render")
            return
        }
        #expect(page.html.contains(#"<a href="/repo/" aria-current="page">Home</a>"#))
        #expect(page.html.contains(#"<a href="/repo/items/a%20b/">Item</a>"#))
        #expect(page.html.contains(#"href="/repo/_skerry/styles."#))
        #expect(page.html.contains(#"<link rel="canonical" href="https://user.github.io/repo/">"#))
        #expect(!page.html.contains(#"href="/items"#))
    }

    @Test func serverAnswersOnlyUnderTheBasePath() async throws {
        let site = basePathSite()
        let server = SiteServer(site: site)
        let home = await server.respond(method: "GET", path: "/repo/")
        #expect(home.status == 200)
        #expect(home.header("Content-Security-Policy")?.contains("report-uri /repo/_skerry/reports") == true)
        #expect(home.header("Reporting-Endpoints") == #"default="/repo/_skerry/reports""#)
        let bare = await server.respond(method: "GET", path: "/repo", query: "q=1")
        #expect(bare.status == 308 && bare.header("Location") == "/repo/?q=1")
        #expect(await server.respond(method: "GET", path: "/").status == 404)
        #expect(await server.respond(method: "GET", path: "/repository/").status == 404)
        let slash = await server.respond(method: "GET", path: "/repo/items/a%20b")
        #expect(slash.status == 308 && slash.header("Location") == "/repo/items/a%20b/")
        let redirect = await server.respond(method: "GET", path: "/repo/go/item")
        #expect(redirect.status == 308 && redirect.header("Location") == "/repo/items/a%20b/")
        let external = await server.respond(method: "GET", path: "/repo/chat")
        #expect(external.header("Location") == "https://chat.example.com/invite")
        let asset = site.assets[0]
        #expect(await server.respond(method: "GET", path: "/repo" + asset.href).status == 200)
        #expect(await server.respond(method: "POST", path: "/repo/_skerry/reports").status == 204)
        let robots = String(decoding: await server.respond(method: "GET", path: "/repo/robots.txt").body, as: UTF8.self)
        #expect(robots.contains("Disallow: /repo/missing/\n"))
        #expect(robots.contains("Sitemap: https://user.github.io/repo/sitemap.xml\n"))
    }

    @Test func buildWritesPrefixedURLsAndUnprefixedFiles() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let site = basePathSite()
        let report = try await StaticBuilder(site: site, outputDirectory: out).build()
        // Files keep site-relative paths: the folder is what the host serves at /repo/.
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "index.html").path))
        #expect(FileManager.default.fileExists(atPath: out.appending(path: String(site.assets[0].href.dropFirst())).path))
        let redirects = try String(contentsOf: out.appending(path: "_redirects"), encoding: .utf8)
        #expect(redirects.contains("/repo/go/item /repo/items/a%20b/ 308\n"))
        #expect(redirects.contains("/repo/chat https://chat.example.com/invite 307\n"))
        let headers = try String(contentsOf: out.appending(path: "_headers"), encoding: .utf8)
        #expect(headers.contains("\n/repo/*\n") && headers.contains("\n/repo/_skerry/*\n") && headers.contains("\n/repo/\n  Cache-Control:"))
        #expect(!headers.contains("\n/*\n"))
        let sitemap = try String(contentsOf: out.appending(path: "sitemap.xml"), encoding: .utf8)
        #expect(sitemap.contains("<loc>https://user.github.io/repo/items/a%20b/</loc>"))
        let refresh = try String(contentsOf: out.appending(path: "go/item/index.html"), encoding: .utf8)
        #expect(refresh.contains(#"url=https://user.github.io/repo/items/a%20b/""#))
        let robots = try String(contentsOf: out.appending(path: "robots.txt"), encoding: .utf8)
        #expect(robots.contains("Disallow: /repo/missing/\n"))
        #expect(report.warnings.contains { $0.contains("robots.txt only takes effect at the root of an origin") && $0.contains("https://user.github.io/robots.txt") })
        let index = try DistIndex.load(from: out)
        #expect(index.basePath == "/repo")

        let prebuilt = try SiteServer(site: site, prebuilt: out)
        #expect(await prebuilt.respond(method: "GET", path: "/repo/").status == 200)
        #expect(await prebuilt.respond(method: "GET", path: "/").status == 404)
    }

    @Test func fixedAndGeneratedFilesUnderTheBasePath() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        var site = basePathSite()
        site.assets.append(.testAdsTxt)
        site.fixedFiles = [.at("/ads.txt", .testAdsTxt)]
        site.generatedFiles = [.feed(items: GeneratedFileTests.items)]
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let headers = try String(contentsOf: out.appending(path: "_headers"), encoding: .utf8)
        #expect(headers.contains("\n/repo/ads.txt\n  Content-Type:") && !headers.contains("\n/ads.txt\n"))
        let html = try String(contentsOf: out.appending(path: "index.html"), encoding: .utf8)
        #expect(html.contains(#"<link rel="alternate" type="application/atom+xml" title="Test Site" href="/repo/feed.xml">"#))
        let feed = try String(contentsOf: out.appending(path: "feed.xml"), encoding: .utf8)
        #expect(feed.contains("<id>https://user.github.io/repo/feed.xml</id>"))
        #expect(feed.contains("<id>https://user.github.io/repo/items/a%20b/</id>"))

        for server in [SiteServer(site: site), try SiteServer(site: site, prebuilt: out)] {
            #expect(await server.respond(method: "GET", path: "/repo/feed.xml").status == 200)
            #expect(await server.respond(method: "GET", path: "/repo/ads.txt").status == 200)
            #expect(await server.respond(method: "GET", path: "/feed.xml").status == 404)
        }
    }

    @Test func rootSitesAreUnchanged() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: makeTestSite(), outputDirectory: out).build()
        let headers = try String(contentsOf: out.appending(path: "_headers"), encoding: .utf8)
        #expect(headers.contains("\n/*\n") && headers.contains("\n/_skerry/*\n"))
        #expect(try DistIndex.load(from: out).basePath == nil)
    }
}
