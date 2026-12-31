import Foundation
import SampleShared
@testable import SampleSiteKit
import Skerry
import SkerryAssets
import SkerryTesting
import Testing

/// The sample with a placeholder image encoder, so these tests run without libvips;
/// SkerryImagesTests builds it with libvips.
let site: Site<Route> = {
    // A production server needs a key to sign sessions and forms.
    let variables = ["SKERRY_STAGE": "production", "SESSION_KEY": String(repeating: "k", count: 40)]
    var site = makeSampleSite(env: try! Env.load(SampleEnv.self, from: variables))
    site.imageEncoder = PlaceholderImageEncoder()
    return site
}()

@Suite("Sample site: rendered HTML snapshots")
struct SnapshotTests {
    @Test(arguments: [
        ("home.html", Route.home),
        ("post-escaping.html", .post(slug: "escaping-by-default")),
        ("post-hello.html", .post(slug: "hello-world")),
        ("post-typed-routes.html", .post(slug: "typed-routes")),
        ("about.html", .about),
        ("search-swift.html", .search(query: "swift")),
    ])
    func snapshot(name: String, route: Route) async throws {
        let html = try await render(route, in: site, request: RequestInfo(method: "GET", headers: [:]))
        let mismatch = snapshotMismatch(html, named: name)
        #expect(mismatch == nil, "\(mismatch ?? "")")
    }

    @Test func notFoundSnapshot() async throws {
        let html = try await SiteRenderer(site: site).renderStatusPage(site.notFound, status: 404).html
        let mismatch = snapshotMismatch(html, named: "404.html")
        #expect(mismatch == nil, "\(mismatch ?? "")")
    }
}

@Suite("Sample site: routes")
struct SampleRouteTests {
    @Test func everyRouteRenders() async throws {
        let check = try await checkEveryRoute(site)
        #expect(Set(check.prerendered) == ["/", "/about/", "/posts/escaping-by-default/", "/posts/typed-routes/", "/posts/hello-world/", "/subscribe/thanks/"])
        // Reached only through links: the home page's topics, the search form's action and the about page.
        #expect(Set(check.onDemand) == ["/search/?q=swift", "/search/?q=security", "/search/", "/subscribe/", "/readers/"])
    }

    @Test func everyRouteIsAccessible() async throws {
        for (path, html) in try await checkEveryRoute(site).html.sorted(by: { $0.key < $1.key }) {
            #expect(accessibilityProblems(in: html) == [], "\(path)")
        }
    }

    @Test func fragmentLinkLandsOnAHeading() async throws {
        let home = try await render(Route.home, in: site)
        #expect(home.contains(#"<a href="/posts/typed-routes/#link-checking">How links are checked</a>"#))
        let post = try await render(Route.post(slug: "typed-routes"), in: site)
        #expect(post.contains(#"<h2 id="link-checking"><span id="checking"></span>How links are checked</h2>"#))
    }

    @Test func pageAnchorLinkLandsOnThePostHeading() async throws {
        let home = try await render(Route.home, in: site)
        #expect(home.contains(#"<a href="/posts/hello-world/#discuss">Discuss the first post</a>"#))
        let post = try await render(Route.post(slug: "hello-world"), in: site)
        #expect(post.contains(#"<h2 id="discuss">Discuss this post</h2>"#))
    }

    @Test func routeEnumIsGeneratedFromTheManifest() {
        // Route comes from Examples/SampleShared/routes.manifest.
        #expect(site.rendering(of: .search(query: "x")) == .onDemand)
        #expect(Route.post(slug: "a b").path == "/posts/a%20b/")
        #expect(Route(location: RouteLocation(["search"], query: ["q": "swift"])) == .search(query: "swift"))
        #expect(Route(location: ["posts"]) == nil)
    }

    @Test func unknownPostIsNotFound() async throws {
        await #expect(throws: PageError.self) {
            _ = try await render(Route.post(slug: "nope"), in: site)
        }
    }

    @Test func postPageMatchesTheDesignExample() async throws {
        let html = try await render(Route.post(slug: "typed-routes"), in: site)
        #expect(html.contains(#"<link rel="canonical" href="https://fieldnotes.example/posts/typed-routes/">"#))
        #expect(html.contains(#"<meta property="og:type" content="article">"#))
        #expect(html.contains(#"<title>Typed routes and links · Field Notes</title>"#))
        #expect(html.contains(#"<time datetime="2026-10-05">October 5, 2026</time>"#))
        #expect(html.contains(#"<p><a href="/">All posts</a></p>"#))
        #expect(html.contains("<h1>Typed routes and links</h1>"))
    }

    @Test func navMarksCurrentPage() async throws {
        let about = try await render(Route.about, in: site)
        #expect(about.contains(#"<li><a href="/about/" aria-current="page">About</a></li>"#))
        #expect(about.contains(#"<li><a href="/">Posts</a></li>"#))
    }

    @Test func escapedTitleNeverBecomesMarkup() async throws {
        let html = try await render(Route.post(slug: "escaping-by-default"), in: site)
        #expect(!html.contains("<script>alert"))
        #expect(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        #expect(html.components(separatedBy: "<script ").count == 2)  // only the JSON-LD block
    }
}

@Suite("Sample site: JSON-LD validation")
struct SampleStructuredDataTests {
    @Test func everyPageValidates() async throws {
        let check = try await checkEveryRoute(site)
        for (path, html) in check.html.sorted(by: { $0.key < $1.key }) {
            let report = SchemaOrgValidator.validate(html: html)
            #expect(report.errors.isEmpty, "\(path):\n\(report)")
            // The sample has no social images yet (phase 2); that is the only allowed warning.
            #expect(report.warnings.allSatisfy { $0.hasSuffix("Google recommends image") }, "\(path):\n\(report)")
        }
    }

    @Test func pageKindsMapToSchemaTypes() async throws {
        let types = { (route: Route) async throws -> [String] in
            SchemaOrgValidator.validate(html: try await render(route, in: site)).types
        }
        #expect(try await types(.home) == ["WebSite", "Person", "CollectionPage", "ItemList", "ListItem", "ListItem", "ListItem"])
        #expect(try await types(.post(slug: "hello-world")) == ["WebSite", "Person", "WebPage", "BlogPosting", "BreadcrumbList", "ListItem", "ListItem"])
        #expect(try await types(.about) == ["WebSite", "Person", "ProfilePage", "Person"])
    }
}

@Suite("Sample site: static build")
struct SampleBuildTests {
    @Test func buildWritesSiteAndPlumbing() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "sample-dist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: site, outputDirectory: out).build()
        #expect(report.pages.count == 6)
        func read(_ path: String) throws -> String { try String(contentsOf: out.appending(path: path), encoding: .utf8) }

        #expect(try read("index.html").hasPrefix("<!DOCTYPE html>"))
        #expect(try read("posts/hello-world/index.html").contains("<h1>Hello, world</h1>"))
        #expect(try read("404.html").contains(#"<meta name="robots" content="noindex">"#))

        let sitemap = try read("sitemap.xml")
        #expect(sitemap.contains("<url><loc>https://fieldnotes.example/posts/escaping-by-default/</loc><lastmod>2026-10-14</lastmod></url>"))
        #expect(!sitemap.contains("search"))
        #expect(sitemap.components(separatedBy: "<url>").count == 6)

        let robots = try read("robots.txt")
        #expect(robots.contains("User-agent: *\nDisallow: /search/\n"))
        #expect(robots.contains("User-agent: ClaudeBot\nDisallow: /\n"))
        #expect(robots.hasSuffix("Sitemap: https://fieldnotes.example/sitemap.xml\n"))

        let redirects = try read("_redirects")
        #expect(redirects.contains("/blog/:slug /posts/:slug/ 308\n/promo / 308\n"))
        #expect(try read("promo/index.html").contains("url=https://fieldnotes.example/"))
        #expect(report.weights.allSatisfy { $0.js.bytes == 0 && $0.wasm.bytes == 0 })
        #expect(report.warnings.isEmpty)

        let headers = try read("_headers")
        #expect(headers.contains("/posts/typed-routes/\n  Cache-Control: public, max-age=0, must-revalidate\n  Last-Modified: Mon, 05 Oct 2026 09:00:00 GMT"))
        #expect(headers.contains("/about/\n  Cache-Control: public, max-age=3600\n"))
        #expect(try read("500.html").contains("<h1>Something went wrong</h1>"))
        #expect(headers.contains("Content-Security-Policy: default-src 'self'"))
        #expect(headers.contains("/_skerry/*\n  Cache-Control: public, max-age=31536000, immutable"))

        // The integrity attribute matches the bytes that were written.
        let css = try Data(contentsOf: out.appending(path: String(PublicAsset.stylesCss.href.dropFirst())))
        #expect(PublicAsset.stylesCss.integrity == "sha256-" + SHA256.base64(Array(css)))
        #expect(try read("index.html").contains(#"integrity="\#(PublicAsset.stylesCss.integrity)""#))
    }
}

@Suite("Sample site: leftovers")
struct SampleLeftoverTests {
    @Test func envConfiguresTheSite() throws {
        let env = try Env.load(SampleEnv.self, from: ["SKERRY_STAGE": "staging", "SITE_URL": "https://staging.fieldnotes.example/", "NEWSLETTER_API_KEY": "nl-secret-77"])
        let staged = makeSampleSite(env: env)
        #expect(staged.stage == .staging && staged.baseURL == "https://staging.fieldnotes.example")
        #expect("\(env.newsletterKey!)" == "‹NEWSLETTER_API_KEY redacted›")
        #expect(throws: EnvError.self) { try Env.load(SampleEnv.self, from: ["SITE_URL": "not a url"]) }
    }

    @Test func searchIsPaginatedThroughTypedQueryParameters() async throws {
        let first = try await render(Route.search(query: "swift"), in: site)
        #expect(first.contains(#"<form method="get" action="/search/"><label for="field-q">Search posts</label><input id="field-q" name="q" type="search" value="swift"><button type="submit">Search</button></form>"#))
        #expect(first.contains(#"<nav aria-label="Result pages"><ul><li>Page 1 of 1</li></ul></nav>"#) == false)  // two matches fit one page
        let posts = try await render(Route.search(query: "s"), in: site)  // all three posts match "s"
        #expect(posts.contains(#"<li>Page 1 of 2</li><li><a href="/search/?page=2&amp;q=s">Next</a></li>"#))
        let second = await SiteServer(site: site).respond(method: "GET", path: "/search/", query: "q=s&page=2")
        #expect(String(decoding: second.body, as: UTF8.self).contains(#"<li><a href="/search/?q=s">Previous</a></li><li>Page 2 of 2</li>"#))
        let beyond = await SiteServer(site: site).respond(method: "GET", path: "/search/", query: "q=s&page=9")
        #expect(beyond.status == 307 && beyond.header("Location") == "/search/?q=s")
    }

    @Test func headerAssertionsOnTheSample() async {
        await expectHeaders(Route.post(slug: "hello-world"), in: site, headers: strictSecurityHeaders)
        await expectHeaders(Route.about, in: site, headers: ["Cache-Control": .equals("public, max-age=3600"), "ETag": .present])
        await expectHeaders(Route.search(query: "swift"), in: site, headers: ["Cache-Control": .equals("private, no-cache")])
    }
}

@Suite("Sample site: production server")
struct SampleProductionServerTests {
    @Test func servesTheBuiltDirectory() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "sample-prod-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let server = try SiteServer(site: site, prebuilt: out)
        let post = await server.respond(method: "GET", path: "/posts/hello-world/")
        let file = try Data(contentsOf: out.appending(path: "posts/hello-world/index.html"))
        #expect(post.status == 200 && post.body == file)
        #expect(post.header("Last-Modified") == "Mon, 28 Sep 2026 09:00:00 GMT")
        #expect(await server.respond(method: "GET", path: "/posts/hello-world/", headers: ["If-Modified-Since": "Tue, 29 Sep 2026 00:00:00 GMT"]).status == 304)
        let search = await server.respond(method: "GET", path: "/search/", query: "q=swift")
        #expect(String(decoding: search.body, as: UTF8.self).contains("Posts matching “swift”"))
        #expect(await server.respond(method: "GET", path: "/blog/hello-world/").status == 308)
    }
}

@Suite("Sample site: server responses")
struct SampleServerTests {
    let server = SiteServer(site: site)

    @Test func prerenderedPageIsCacheableWithETag() async throws {
        let response = await server.respond(method: "GET", path: "/posts/hello-world/")
        #expect(response.status == 200)
        #expect(response.header("Cache-Control") == "public, max-age=0, must-revalidate")
        #expect(response.header("Content-Security-Policy")?.contains("report-to default") == true)
        let etag = try #require(response.header("ETag"))
        let again = await server.respond(method: "GET", path: "/posts/hello-world/", headers: ["If-None-Match": etag])
        #expect(again.status == 304)
        #expect(again.body.isEmpty)
    }

    @Test func conditionalRequestsUseETagAndLastModified() async throws {
        let first = await server.respond(method: "GET", path: "/posts/escaping-by-default/")
        #expect(first.header("Last-Modified") == "Wed, 14 Oct 2026 09:00:00 GMT")
        let etag = try #require(first.header("ETag"))
        let later = await server.respond(method: "GET", path: "/posts/escaping-by-default/", headers: ["If-Modified-Since": "Thu, 15 Oct 2026 00:00:00 GMT"])
        #expect(later.status == 304)
        let same = await server.respond(method: "GET", path: "/posts/escaping-by-default/", headers: ["If-Modified-Since": "Wed, 14 Oct 2026 09:00:00 GMT"])
        #expect(same.status == 304)
        let earlier = await server.respond(method: "GET", path: "/posts/escaping-by-default/", headers: ["If-Modified-Since": "Tue, 13 Oct 2026 00:00:00 GMT"])
        #expect(earlier.status == 200)
        // If-None-Match wins over If-Modified-Since.
        let staleTag = await server.respond(method: "GET", path: "/posts/escaping-by-default/", headers: ["If-None-Match": "\"old\"", "If-Modified-Since": "Thu, 15 Oct 2026 00:00:00 GMT"])
        #expect(staleTag.status == 200)
        let weak = await server.respond(method: "GET", path: "/posts/escaping-by-default/", headers: ["If-None-Match": "W/" + etag])
        #expect(weak.status == 304)
        // Undated pages still get an ETag but no Last-Modified.
        let about = await server.respond(method: "GET", path: "/about/")
        #expect(about.header("ETag") != nil && about.header("Last-Modified") == nil)
        let css = await server.respond(method: "GET", path: PublicAsset.stylesCss.href, headers: ["If-None-Match": "\"\(PublicAsset.stylesCss.contentHash)\""])
        #expect(css.status == 304)
    }

    @Test func oldBlogURLsRedirect() async {
        let response = await server.respond(method: "GET", path: "/blog/hello-world/")
        #expect(response.status == 308)
        #expect(response.header("Location") == "/posts/hello-world/")
    }

    @Test func onDemandPageReadsTheQuery() async throws {
        let response = await server.respond(method: "GET", path: "/search/", query: "q=security")
        #expect(response.status == 200)
        #expect(response.header("Cache-Control") == "private, no-cache")
        let html = String(decoding: response.body, as: UTF8.self)
        #expect(html.contains("Posts matching “security”"))
        #expect(html.contains("escaping-by-default"))
        #expect(!html.contains("hello-world"))
    }

    @Test func unknownPathsGetTheNotFoundPage() async {
        for path in ["/nope/", "/posts/missing/", "/posts/../etc/passwd"] {
            let response = await server.respond(method: "GET", path: path)
            #expect(response.status == 404, "\(path)")
            #expect(String(decoding: response.body, as: UTF8.self).contains("<h1>Page not found</h1>"))
        }
    }

    @Test func missingTrailingSlashRedirects() async {
        let response = await server.respond(method: "GET", path: "/about")
        #expect(response.status == 308)
        #expect(response.header("Location") == "/about/")
    }

    @Test func assetsAndPlumbing() async {
        let css = await server.respond(method: "GET", path: PublicAsset.stylesCss.href)
        #expect(css.status == 200)
        #expect(css.header("Cache-Control") == "public, max-age=31536000, immutable")
        #expect(css.header("Content-Type") == "text/css; charset=utf-8")
        let robots = await server.respond(method: "GET", path: "/robots.txt")
        #expect(String(decoding: robots.body, as: UTF8.self).contains("Disallow: /search/"))
        let sitemap = await server.respond(method: "GET", path: "/sitemap.xml")
        #expect(String(decoding: sitemap.body, as: UTF8.self).contains("<loc>https://fieldnotes.example/about/</loc>"))
        let report = await server.respond(method: "POST", path: "/_skerry/reports")
        #expect(report.status == 204)
        let post = await server.respond(method: "POST", path: "/")
        #expect(post.status == 405)
    }
}
