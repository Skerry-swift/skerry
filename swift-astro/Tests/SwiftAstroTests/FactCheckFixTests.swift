import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

// Fixes from FACT-CHECK.md (rows 1, 7, 8, 9 and 23).

@Suite("Staging is crawlable and noindex (row 1)")
struct StagingNoindexTests {
    func staging() -> Site<TestRoute> {
        var site = makeTestSite()
        site.stage = .staging
        return site
    }

    @Test func everyResponseSaysNoindex() async {
        let server = SiteServer(site: staging())
        for path in ["/", "/robots.txt", "/sitemap.xml", "/nope/", "/items/a%20b"] {
            let response = await server.respond(method: "GET", path: path)
            #expect(response.header("X-Robots-Tag") == "noindex", "\(path) → \(response.status)")
        }
        let robots = await server.respond(method: "GET", path: "/robots.txt")
        #expect(!String(decoding: robots.body, as: UTF8.self).contains("Disallow: /"))
    }

    @Test func productionSendsNoNoindex() async {
        let response = await SiteServer(site: makeTestSite()).respond(method: "GET", path: "/")
        #expect(response.header("X-Robots-Tag") == nil)
    }

    @Test func staticOutputAllowsCrawling() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: staging(), outputDirectory: out).build()
        let robots = try String(contentsOf: out.appending(path: "robots.txt"), encoding: .utf8)
        #expect(robots.contains("User-agent: *\nDisallow:\n") && !robots.contains("Disallow: /"))
        let headers = try String(contentsOf: out.appending(path: "_headers"), encoding: .utf8)
        #expect(headers.contains("/*\n") && headers.contains("  X-Robots-Tag: noindex\n"))
    }

    @Test func metaFallbackPutsNoindexInThePage() async throws {
        var site = staging()
        site.staticHeaders = .metaFallback
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let html = try String(contentsOf: out.appending(path: "index.html"), encoding: .utf8)
        #expect(html.contains(#"<meta name="robots" content="noindex">"#))
    }
}

struct IsolatedPage: PrerenderedPage {
    @TaskLocal static var mode = PageSecurity.crossOriginIsolated
    static var security: PageSecurity { mode }
    var meta: PageMeta<TestRoute> { PageMeta(title: "Playground", description: "d") }
    var content: some HTML { Heading("Playground") }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> IsolatedPage { IsolatedPage() }
}

@Suite("Cross-origin isolation defaults to require-corp (row 7)")
struct IsolationTests {
    @Test func defaultIsRequireCorp() async throws {
        let site = makeTestSite(pages: [IsolatedPage.self])
        await expectHeaders(TestRoute.home, in: site, headers: [
            "Cross-Origin-Opener-Policy": .equals("same-origin"),
            "Cross-Origin-Embedder-Policy": .equals("require-corp; report-to=\"default\""),
        ])
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let headers = try String(contentsOf: out.appending(path: "_headers"), encoding: .utf8)
        // Static hosts have no report endpoint, so no report-to there.
        #expect(headers.contains("\n/\n  Cache-Control: public, max-age=0, must-revalidate\n  Cross-Origin-Embedder-Policy: require-corp\n"))
        await expectHeaders(TestRoute.home, in: site, server: try SiteServer(site: site, prebuilt: out), headers: [
            "Cross-Origin-Embedder-Policy": .equals("require-corp; report-to=\"default\""),
        ])
    }

    @Test func credentiallessIsAnOptIn() async {
        await IsolatedPage.$mode.withValue(.crossOriginIsolated(.credentialless)) {
            await expectHeaders(TestRoute.home, in: makeTestSite(pages: [IsolatedPage.self]), headers: [
                "Cross-Origin-Embedder-Policy": .equals("credentialless; report-to=\"default\""),
            ])
        }
    }

    @Test func ordinaryPagesSendNoCOEP() async {
        await expectHeaders(TestRoute.home, in: makeTestSite(), headers: ["Cross-Origin-Embedder-Policy": .absent])
    }

    @Test func isolationOverridesPopupsOnTheServerAndFailsTheBuild() async throws {
        var site = makeTestSite(pages: [IsolatedPage.self])
        site.security = site.security.allowPopups
        await expectHeaders(TestRoute.home, in: site, headers: ["Cross-Origin-Opener-Policy": .equals("same-origin")])
        let error = await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: site, outputDirectory: scratch()).build()
        }
        #expect(error?.problems == ["/ is cross-origin isolated, which needs COOP same-origin, but the site's policy allows popups"])
    }
}

@Suite("Each reporting policy names its endpoint (row 8)")
struct ReportingTests {
    @Test func serverHeadersNameTheEndpoint() {
        let page = Dictionary(uniqueKeysWithValues: SecurityPolicy.strict.pageHeaders(stage: .production, target: .server))
        #expect(page["Content-Security-Policy"]?.hasSuffix("; report-to default; report-uri /_astro/reports") == true)
        #expect(page["Integrity-Policy"] == "blocked-destinations=(script), endpoints=(default)")
        #expect(page["Reporting-Endpoints"] == "default=\"/_astro/reports\"")
        let coep = SecurityPolicy.strict.isolationHeaders(.crossOriginIsolated, target: .server)
        #expect(coep.first! == ("Cross-Origin-Embedder-Policy", "require-corp; report-to=\"default\""))
    }

    @Test func reportOnlyFormsKeepTheirEndpoints() {
        let policy = SecurityPolicy.strict.reportingOnly
        let page = Dictionary(uniqueKeysWithValues: policy.pageHeaders(stage: .production, target: .server))
        #expect(page["Content-Security-Policy-Report-Only"]?.contains("report-to default; report-uri /_astro/reports") == true)
        #expect(page["Integrity-Policy-Report-Only"] == "blocked-destinations=(script), endpoints=(default)")
        #expect(policy.isolationHeaders(.crossOriginIsolated, target: .server).first! == ("Cross-Origin-Embedder-Policy-Report-Only", "require-corp; report-to=\"default\""))
    }

    @Test func staticHostsNameNoEndpoint() {
        let page = Dictionary(uniqueKeysWithValues: SecurityPolicy.strict.pageHeaders(stage: .production, target: .staticHost))
        #expect(page["Content-Security-Policy"]?.contains("report-") == false)
        #expect(page["Reporting-Endpoints"] == nil)
        #expect(SecurityPolicy.strict.isolationHeaders(.crossOriginIsolated, target: .staticHost).first! == ("Cross-Origin-Embedder-Policy", "require-corp"))
        #expect(!SecurityPolicy.strict.metaContentSecurityPolicy(stage: .production).contains("report"))
    }
}

@Suite("AI crawlers by purpose (row 9)")
struct CrawlerPurposeTests {
    typealias Crawler = Robots<TestRoute>.Crawler

    @Test func tokensAreGroupedByPurpose() {
        let byPurpose = Dictionary(grouping: Crawler.allCases, by: \.purpose).mapValues { Set($0.map(\.rawValue)) }
        #expect(byPurpose[.training] == ["GPTBot", "ClaudeBot", "Google-Extended", "Applebot-Extended", "CCBot", "meta-externalagent"])
        #expect(byPurpose[.search] == ["OAI-SearchBot", "Claude-SearchBot", "PerplexityBot", "meta-webindexer"])
        #expect(byPurpose[.userInitiated] == ["ChatGPT-User", "Claude-User", "Perplexity-User", "meta-externalfetcher"])
        #expect(!Crawler.allCases.map(\.rawValue).contains("Bytespider"))
    }

    func agents(_ robots: Robots<TestRoute>) -> [String] {
        robots.render(sitemapURL: "x", stage: .production).components(separatedBy: "\n")
            .filter { $0.hasPrefix("User-agent: ") && $0 != "User-agent: *" }.map { String($0.dropFirst(12)) }
    }

    @Test func defaultBlocksTrainingOnly() {
        #expect(agents(Robots.allowAll.blockAICrawlers()) == ["GPTBot", "ClaudeBot", "Google-Extended", "Applebot-Extended", "CCBot", "meta-externalagent"])
    }

    @Test func searchIsAnExplicitAddition() {
        let names = agents(Robots.allowAll.blockAICrawlers(.training, .search))
        #expect(names.count == 10 && names.contains("OAI-SearchBot") && !names.contains("ChatGPT-User"))
    }

    @Test func namedListStillCompiles() {
        #expect(agents(Robots.allowAll.blockAICrawlers([.gptBot, .claudeBot, .googleExtended, .ccBot])) == ["GPTBot", "ClaudeBot", "Google-Extended", "CCBot"])
    }
}

@Suite("Sitemap splits by size too (row 23)")
struct SitemapSizeTests {
    @Test func splitsPastTheByteLimit() {
        let entries = (0..<10).map { SitemapEntry(url: "https://test.example/\($0)/", lastModified: nil) }
        let one = Sitemap.files(for: entries, baseURL: "https://test.example")
        #expect(one.map(\.name) == ["sitemap.xml"])
        let limit = Sitemap.urlsetHeader.utf8.count + Sitemap.urlsetFooter.utf8.count + 4 * 50
        let files = Sitemap.files(for: entries, baseURL: "https://test.example", maxBytes: limit)
        #expect(files[0].contents.contains("<sitemapindex"))
        #expect(files.count > 2)
        for file in files.dropFirst() {
            #expect(file.contents.utf8.count <= limit, "\(file.name)")
        }
        let listed = files.dropFirst().map { $0.contents.components(separatedBy: "<url>").count - 1 }.reduce(0, +)
        #expect(listed == 10)
    }

    @Test func defaultsAreGooglesLimits() {
        #expect(Sitemap.maxURLs == 50_000 && Sitemap.maxBytes == 52_428_800)
    }
}
