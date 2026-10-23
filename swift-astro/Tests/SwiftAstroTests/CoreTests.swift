import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

@Suite("Routes and links")
struct RouteTests {
    @Test func pathsAreEncodedAndParsedBack() throws {
        let route = TestRoute.item(id: "a b/ü")
        #expect(route.path == "/items/a%20b%2F%C3%BC/")
        let location = try #require(RouteLocation(path: route.path))
        #expect(TestRoute(location: location) == route)
    }

    @Test func queryItemsRoundTrip() throws {
        let location = RouteLocation(["search"], query: ["q": "swift & web", "page": "2"])
        #expect(location.href == "/search/?page=2&q=swift%20%26%20web")
        #expect(RouteLocation(path: "/search/", query: "q=swift+%26+web&page=2") == location)
    }

    @Test func dotSegmentsAndBadEncodingsAreRejected() {
        #expect(RouteLocation(path: "/items/../etc/") == nil)
        #expect(RouteLocation(path: "/items/%2E%2E/") == nil)
        #expect(RouteLocation(path: "/items/%zz/") == nil)
    }

    @Test func renderingComesFromThePageType() {
        let site = decisionSite()
        #expect(site.rendering(of: .home) == .prerender)
        #expect(site.rendering(of: .live) == .onDemand)
        #expect(decisionSite(liveIsPrerendered: true).rendering(of: .live) == .prerender)
    }

    @Test func linkMarksTheCurrentPage() async throws {
        let html = try await render(TestHome(), at: .home, in: makeTestSite())
        #expect(html.contains(#"<nav aria-label="Main"><a href="/" aria-current="page">Home</a></nav>"#))
        #expect(html.contains(#"<a href="/items/a%20b/">Item</a>"#))
        let other = try await render(TestHome(), at: .item(id: "a b"), in: makeTestSite())
        #expect(other.contains(#"<a href="/items/a%20b/" aria-current="page">Item</a>"#))
        #expect(!other.contains(#"<a href="/" aria-current"#))
    }
}

@Suite("Headings and landmarks")
struct OutlineTests {
    @Test func levelsFollowNesting() async throws {
        struct Outlined: PageContent {
            var meta: PageMeta<TestRoute> { .status(title: "t", description: "d") }
            var content: some HTML {
                Article {
                    Heading("One")
                    Section {
                        Heading("Two")
                        Section { Heading("Three") }
                    }
                    Section { Heading("Two again") }
                }
                Aside { Heading("Aside two") }
            }
        }
        let html = try await SiteRenderer(site: makeTestSite()).render(content: Outlined(), at: nil).html
        #expect(html.contains("<article><h1>One</h1><section><h2>Two</h2><section><h3>Three</h3></section></section><section><h2>Two again</h2></section></article><aside><h2>Aside two</h2></aside>"))
    }

    @Test func pageOwnsDocumentShell() async throws {
        let html = try await render(TestHome(), at: .home, in: makeTestSite())
        #expect(html.hasPrefix(#"<!DOCTYPE html><html lang="en"><head><meta charset="UTF-8">"#))
        #expect(html.contains(##"<body><a class="skip-link" href="#main">Skip to content</a><nav"##))
        #expect(html.contains(#"<main id="main" tabindex="-1"><h1>Home</h1>"#))
        #expect(html.contains(#"<link rel="canonical" href="https://test.example/">"#))
    }
}

@Suite("Hashing")
struct HashTests {
    @Test func sha256MatchesKnownVectors() {
        #expect(SHA256.hex(Array("".utf8)) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256.hex(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let long = Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)
        #expect(SHA256.hex(long) == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        #expect(SHA256.base64(Array("abc".utf8)) == "ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=")
    }

    /// RFC 4231 test cases 1, 2 and 6 (a key longer than the block), and a key of exactly one block.
    @Test func hmacSHA256MatchesKnownVectors() {
        func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
        #expect(hex(HMAC.sha256(key: [UInt8](repeating: 0x0b, count: 20), message: Array("Hi There".utf8)))
            == "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
        #expect(hex(HMAC.sha256(key: Array("Jefe".utf8), message: Array("what do ya want for nothing?".utf8)))
            == "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
        #expect(hex(HMAC.sha256(key: [UInt8](repeating: 0xaa, count: 131), message: Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8)))
            == "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
        #expect(hex(HMAC.sha256(key: [UInt8](repeating: UInt8(ascii: "k"), count: 64), message: [UInt8]()))
            == "83026a325aaee70e36cfe607536aa1054104ad1077c36134810d4ccded1ccd3b")
    }

    @Test func macComparisonNeedsEqualLengthAndBytes() {
        #expect(HMAC.equal([1, 2, 3], [1, 2, 3]))
        #expect(!HMAC.equal([1, 2, 3], [1, 2, 4]))
        #expect(!HMAC.equal([1, 2, 3], [1, 2]))
        #expect(HMAC.equal([UInt8](), [UInt8]()))
    }
}

@Suite("Robots, sitemap and headers")
struct PlumbingTests {
    @Test func robotsListsRulesAndSitemap() {
        let robots = Robots<TestRoute>.allowAll.disallow(.missing).blockAICrawlers([.gptBot])
        #expect(robots.render(sitemapURL: "https://test.example/sitemap.xml", stage: .production) == """
        User-agent: GPTBot
        Disallow: /

        User-agent: *
        Disallow: /missing/

        Sitemap: https://test.example/sitemap.xml

        """)
    }

    @Test func stagingAllowsCrawlingAndSaysNoindex() {
        let text = Robots<TestRoute>.allowAll.disallow(.missing).blockAICrawlers().render(sitemapURL: "x", stage: .staging)
        #expect(text.hasSuffix("User-agent: *\nDisallow:\n"))
        #expect(!text.contains("Disallow: /"))
        let headers = SecurityPolicy.strict.pageHeaders(stage: .staging, target: .server)
        #expect(headers.contains { $0 == ("X-Robots-Tag", "noindex") })
        #expect(!headers.contains { $0.0 == "Strict-Transport-Security" })
    }

    @Test func strictDefaultsMatchTheDesign() {
        let headers = Dictionary(uniqueKeysWithValues: SecurityPolicy.strict.pageHeaders(stage: .production, target: .server))
        #expect(headers["Content-Security-Policy"] == "default-src 'self'; script-src 'none'; style-src 'self'; img-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'; upgrade-insecure-requests; report-to default; report-uri /_astro/reports")
        #expect(headers["Strict-Transport-Security"] == "max-age=63072000; includeSubDomains")
        #expect(headers["X-Content-Type-Options"] == "nosniff")
        #expect(headers["Referrer-Policy"] == "strict-origin-when-cross-origin")
        #expect(headers["X-Frame-Options"] == "DENY")
        #expect(headers["Cross-Origin-Opener-Policy"] == "same-origin")
        #expect(headers["Integrity-Policy"] == "blocked-destinations=(script), endpoints=(default)")
        #expect(headers["Reporting-Endpoints"] == #"default="/_astro/reports""#)
        #expect(headers["Cross-Origin-Embedder-Policy"] == nil)
        #expect(headers["Permissions-Policy"]?.hasPrefix("camera=(), microphone=(), geolocation=()") == true)
        let preload = Dictionary(uniqueKeysWithValues: SecurityPolicy.strict.hsts(.preload).allowImages(from: "https://cdn.example").pageHeaders(stage: .production, target: .staticHost))
        #expect(preload["Strict-Transport-Security"] == "max-age=63072000; includeSubDomains; preload")
        #expect(preload["Content-Security-Policy"]?.contains("img-src 'self' https://cdn.example") == true)
        #expect(preload["Reporting-Endpoints"] == nil)
    }

    @Test func sitemapSplitsPast50000URLs() {
        let entries = (0..<50_001).map { SitemapEntry(url: "https://test.example/\($0)/", lastModified: nil) }
        let files = Sitemap.files(for: entries, baseURL: "https://test.example")
        #expect(files.map(\.name) == ["sitemap.xml", "sitemap-1.xml", "sitemap-2.xml"])
        #expect(files[0].contents.contains("<sitemapindex"))
        #expect(files[0].contents.contains("<loc>https://test.example/sitemap-2.xml</loc>"))
    }
}

@Suite("Static build checks")
struct BuildCheckTests {
    func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "swift-astro-tests-\(UUID().uuidString)")
    }

    @Test func buildWritesEveryRoute() async throws {
        let out = tempDir()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: makeTestSite(), outputDirectory: out).build()
        #expect(report.pages == ["/", "/items/a%20b/"])
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "items/a b/index.html").path))
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "404.html").path))
        // A second build replaces the directory it created.
        try await StaticBuilder(site: makeTestSite(), outputDirectory: out).build()
    }

    @Test func refusesToReplaceAForeignDirectory() async throws {
        let out = tempDir()
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try Data("keep me".utf8).write(to: out.appending(path: "important.txt"))
        defer { try? FileManager.default.removeItem(at: out) }
        await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: makeTestSite(), outputDirectory: out).build()
        }
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "important.txt").path))
    }

    @Test(arguments: [false, true])
    func linkToUnbuiltRouteFailsTheBuild(link: Bool) async throws {
        try await ConfigurablePage.$config.withValue(.init(linkMissing: link)) { try await linkToUnbuiltRoute(link: link) }
    }

    func linkToUnbuiltRoute(link: Bool) async throws {
        let out = tempDir()
        defer { try? FileManager.default.removeItem(at: out) }
        let build = { _ = try await StaticBuilder(site: makeTestSite(pages: [ConfigurablePage.self]), outputDirectory: out).build() }
        if link {
            let error = await #expect(throws: SiteBuildError.self) { try await build() }
            #expect(error?.problems == ["/ links to /missing/, which no page builds"])
        } else {
            try await build()
        }
    }

    @Test func noindexPageThatRobotsBlocksFailsTheBuild() async throws {
        try await ConfigurablePage.$config.withValue(.init(noindex: true)) { try await noindexBlocked() }
    }

    func noindexBlocked() async throws {
        let site = makeTestSite(pages: [ConfigurablePage.self], robots: Robots.allowAll.disallow(.home))
        let error = await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: site, outputDirectory: tempDir()).build()
        }
        #expect(error?.problems.first?.contains("noindex but robots.txt disallows it") == true)
    }

    @Test func routeClaimedByTheWrongPageFailsPlanning() async throws {
        let site = Site<TestRoute>(
            name: "x", url: "https://x.example", publisher: .organization(name: "x"),
            pages: [TestHome.self, ConfigurablePage.self], page: { _ in TestHome.self },
            layout: TestLayout(), notFound: TestStatus()
        )
        let error = await #expect(throws: SiteBuildError.self) { try await planRoutes(for: site) }
        #expect(error?.problems.contains { $0.contains("ConfigurablePage.routes lists /, but the site routes it to TestHome") } == true)
    }
}
