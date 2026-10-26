import Foundation
import Testing
@testable import SwiftAstro

@Suite("Generated files and feeds")
struct GeneratedFileTests {
    static let items: @Sendable (Site<TestRoute>) -> [FeedItem<TestRoute>] = { _ in
        [
            FeedItem(route: .home, title: "Welcome & hello", published: Date(timeIntervalSince1970: 1_790_000_000), updated: Date(timeIntervalSince1970: 1_791_000_000), author: "Ada"),
            FeedItem(route: .item(id: "a b"), title: "Item", summary: "<b>not markup</b>", published: Date(timeIntervalSince1970: 1_792_000_000)),
        ]
    }

    func site(_ files: [GeneratedFile<TestRoute>]) -> Site<TestRoute> {
        var site = makeTestSite()
        site.generatedFiles = files
        return site
    }

    func build(_ site: Site<TestRoute>) async throws -> URL {
        let out = scratch()
        try await StaticBuilder(site: site, outputDirectory: out).build()
        return out
    }

    func buildProblems(_ site: Site<TestRoute>) async -> [String] {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        do {
            try await StaticBuilder(site: site, outputDirectory: out).build()
            return []
        } catch let error as SiteBuildError {
            return error.problems
        } catch {
            return ["\(error)"]
        }
    }

    @Test func atomFeedIsWrittenNewestFirstAndEscaped() async throws {
        let out = try await build(site([.feed(items: Self.items)]))
        defer { try? FileManager.default.removeItem(at: out) }
        let feed = try String(contentsOf: out.appending(path: "feed.xml"), encoding: .utf8)
        #expect(feed == """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom" xml:lang="en">
          <title>Test Site</title>
          <id>https://test.example/feed.xml</id>
          <link rel="self" type="application/atom+xml" href="https://test.example/feed.xml"/>
          <link rel="alternate" type="text/html" href="https://test.example/"/>
          <updated>2026-10-14T17:46:40Z</updated>
          <author><name>Test Org</name></author>
          <entry>
            <title>Item</title>
            <link rel="alternate" type="text/html" href="https://test.example/items/a%20b/"/>
            <id>https://test.example/items/a%20b/</id>
            <published>2026-10-14T17:46:40Z</published>
            <updated>2026-10-14T17:46:40Z</updated>
            <summary>&lt;b&gt;not markup&lt;/b&gt;</summary>
          </entry>
          <entry>
            <title>Welcome &amp; hello</title>
            <link rel="alternate" type="text/html" href="https://test.example/"/>
            <id>https://test.example/</id>
            <published>2026-09-21T14:13:20Z</published>
            <updated>2026-10-03T04:00:00Z</updated>
            <author><name>Ada</name></author>
          </entry>
        </feed>

        """)
    }

    @Test func rssFeed() async throws {
        let out = try await build(site([.feed("/blog/rss.xml", format: .rss, title: "Posts", description: "All posts", items: Self.items)]))
        defer { try? FileManager.default.removeItem(at: out) }
        let feed = try String(contentsOf: out.appending(path: "blog/rss.xml"), encoding: .utf8)
        #expect(feed.hasPrefix("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<rss version=\"2.0\" xmlns:atom=\"http://www.w3.org/2005/Atom\">\n<channel>\n"))
        #expect(feed.contains("  <title>Posts</title>\n  <link>https://test.example/</link>\n  <description>All posts</description>\n  <language>en</language>\n"))
        #expect(feed.contains(#"<atom:link href="https://test.example/blog/rss.xml" rel="self" type="application/rss+xml"/>"#))
        #expect(feed.contains("<lastBuildDate>Wed, 14 Oct 2026 17:46:40 GMT</lastBuildDate>"))
        #expect(feed.contains("""
          <item>
            <title>Item</title>
            <link>https://test.example/items/a%20b/</link>
            <guid isPermaLink="true">https://test.example/items/a%20b/</guid>
            <pubDate>Wed, 14 Oct 2026 17:46:40 GMT</pubDate>
            <description>&lt;b&gt;not markup&lt;/b&gt;</description>
          </item>
        """))
        #expect(feed.range(of: "<title>Item</title>")!.lowerBound < feed.range(of: "<title>Welcome &amp; hello</title>")!.lowerBound)
        #expect(feed.hasSuffix("</channel>\n</rss>\n"))
    }

    @Test func jsonFeed() async throws {
        let out = try await build(site([.feed("/feed.json", format: .json, items: Self.items)]))
        defer { try? FileManager.default.removeItem(at: out) }
        let data = try Data(contentsOf: out.appending(path: "feed.json"))
        let feed = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(feed["version"] as? String == "https://jsonfeed.org/version/1.1")
        #expect(feed["feed_url"] as? String == "https://test.example/feed.json")
        #expect(feed["home_page_url"] as? String == "https://test.example/")
        let items = try #require(feed["items"] as? [[String: Any]])
        #expect(items.map { $0["id"] as? String } == ["https://test.example/items/a%20b/", "https://test.example/"])
        #expect(items[0]["summary"] as? String == "<b>not markup</b>")
        #expect(items[1]["date_modified"] as? String == "2026-10-03T04:00:00Z")
        #expect((items[1]["authors"] as? [[String: String]])?.first?["name"] == "Ada")
    }

    @Test func pagesLinkToFeedsForAutodiscovery() async {
        let server = SiteServer(site: site([.feed(items: Self.items), .feed("/feed.json", format: .json, title: "JSON", items: Self.items), .text("/humans.txt") { _ in "x" }]))
        let html = String(decoding: await server.respond(method: "GET", path: "/").body, as: UTF8.self)
        #expect(html.contains(#"<link rel="alternate" type="application/atom+xml" title="Test Site" href="/feed.xml">"#))
        #expect(html.contains(#"<link rel="alternate" type="application/feed+json" title="JSON" href="/feed.json">"#))
        #expect(!html.contains("humans.txt"))
    }

    @Test func textAndJSONFiles() async throws {
        let files: [GeneratedFile<TestRoute>] = [
            .text("/humans.txt") { site in "Made by \(site.name)\n" },
            .json("/api/index.json") { _ in ["b": "/x/", "a": "1"] },
        ]
        let out = try await build(site(files))
        defer { try? FileManager.default.removeItem(at: out) }
        #expect(try String(contentsOf: out.appending(path: "humans.txt"), encoding: .utf8) == "Made by Test Site\n")
        #expect(try String(contentsOf: out.appending(path: "api/index.json"), encoding: .utf8) == #"{"a":"1","b":"/x/"}"#)
    }

    @Test func servedTheSameInDevelopmentAndFromTheBuild() async throws {
        let site = site([.feed(items: Self.items), .text("/humans.txt") { _ in "hi\n" }])
        let out = try await build(site)
        defer { try? FileManager.default.removeItem(at: out) }
        let development = SiteServer(site: site)
        let production = try SiteServer(site: site, prebuilt: out)
        for (path, type) in [("/feed.xml", "application/xml; charset=utf-8"), ("/humans.txt", "text/plain; charset=utf-8")] {
            let file = try Data(contentsOf: out.appending(path: String(path.dropFirst())))
            for server in [development, production] {
                let response = await server.respond(method: "GET", path: path)
                #expect(response.status == 200 && response.body == file, "\(path)")
                #expect(response.header("Content-Type") == type)
            }
        }
        // Edits to the built file show in production, so it is served, not regenerated.
        try Data("edited".utf8).write(to: out.appending(path: "humans.txt"))
        #expect(await production.respond(method: "GET", path: "/humans.txt").body == Data("edited".utf8))
    }

    @Test func badPathsFailTheBuild() async {
        let problems = await buildProblems(site([
            .text("/robots.txt") { _ in "" },
            .text("/sitemap-2.xml") { _ in "" },
            .text("/_astro/x.txt") { _ in "" },
            .text("notes.txt") { _ in "" },
            .text("/notes.md") { _ in "" },
            .text("/dup.txt") { _ in "" },
            .text("/dup.txt") { _ in "" },
            .feed("/feed.json", items: Self.items),
        ]))
        #expect(problems == [
            "feed /feed.json is atom, so its path needs a .xml extension",
            "generated file /_astro/x.txt is a path the build writes itself",
            "generated file /dup.txt is declared 2 times",
            "generated file /notes.md needs a .txt, .xml or .json extension, so static hosts send the right Content-Type",
            "generated file /robots.txt is a path the build writes itself",
            "generated file /sitemap-2.xml is a path the build writes itself",
            "generated file notes.txt needs an absolute path to a file, such as /feed.xml",
        ])
    }

    @Test func aFileCannotTakeARoutesDirectory() {
        let site = site([.text("/items/list.json") { _ in "" }, .text("/items/other.json") { _ in "" }])
        #expect(GeneratedFileCheck.problems(site: site, built: [.home, .item(id: "list.json"), .item(id: "x")]) == [
            "generated file /items/list.json is where /items/list.json/ needs a directory",
        ])
    }

    @Test func aFixedFileCannotReplaceAGeneratedFile() async {
        var site = site([.text("/humans.txt") { _ in "generated" }])
        site.fixedFiles = [.at("/humans.txt", PublicAsset(source: "humans.txt", contents: Data("fixed".utf8)))]
        #expect(await buildProblems(site) == ["fixed file /humans.txt would replace /humans.txt, which the build writes"])
    }

    @Test func feedProblemsFailTheBuild() async {
        let problems = await buildProblems(site([
            .feed("/empty.xml") { _ in [] },
            .feed("/broken.xml") { _ in
                [
                    FeedItem(route: .missing, title: "", published: Date(timeIntervalSince1970: 0)),
                    FeedItem(route: .home, title: "One", published: Date(timeIntervalSince1970: 0)),
                    FeedItem(route: .home, title: "Two", published: Date(timeIntervalSince1970: 1)),
                ]
            },
        ]))
        #expect(problems == [
            "feed /empty.xml has no items",
            "feed /broken.xml has an item without a title: /missing/",
            "feed /broken.xml lists https://test.example/ 2 times",
            "/broken.xml links to /missing/, which no page builds",
        ])
    }

    @Test func aSecretInAGeneratedFileFailsTheBuild() async {
        let secret = Secret(key: "GENERATED_FILE_TEST_KEY", value: "generated-file-secret-value")
        let problems = await buildProblems(site([.text("/leak.txt") { _ in secret.reveal() }]))
        #expect(problems == ["/leak.txt contains the value of a Secret from Env; secrets must stay server-side"])
    }
}
