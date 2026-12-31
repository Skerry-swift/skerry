import Foundation
import Testing
@testable import Skerry
import SkerryTesting

// MARK: - Env

struct TestEnv: EnvConfig {
    let stage: Stage
    let port: Int
    let siteURL: String
    let debug: Bool
    let apiKey: Secret
    let name: String

    init(from env: EnvReader) throws {
        stage = try env.stage()
        port = try env.int("PORT", default: 8080)
        siteURL = try env.url("SITE_URL")
        debug = try env.bool("DEBUG", default: false)
        apiKey = try env.secret("API_KEY")
        name = try env.string("NAME", default: "site")
    }
}

@Suite("Env (item 1)")
struct EnvTests {
    @Test func readsTypedValues() throws {
        let env = try Env.load(TestEnv.self, from: [
            "SKERRY_STAGE": "staging", "PORT": "9000", "SITE_URL": "https://a.example/", "DEBUG": "yes", "API_KEY": "k-123456789",
        ])
        #expect(env.stage == .staging && env.port == 9000 && env.siteURL == "https://a.example" && env.debug && env.name == "site")
        #expect(env.apiKey.reveal() == "k-123456789")
    }

    @Test func reportsEveryProblemAtOnce() {
        #expect {
            try Env.load(TestEnv.self, from: ["SKERRY_STAGE": "prod", "PORT": "eighty", "SITE_URL": "ftp://x", "DEBUG": "maybe"])
        } throws: { error in
            (error as? EnvError)?.problems == [
                "SKERRY_STAGE must be production, staging or development, got \"prod\"",
                "PORT must be an integer, got \"eighty\"",
                "SITE_URL must be an absolute http or https URL, got \"ftp://x\"",
                "DEBUG must be true or false, got \"maybe\"",
                "API_KEY is required but not set",
            ]
        }
    }

    @Test func missingValueStopsTheProcess() async {
        await #expect(processExitsWith: .exitCode(78)) {
            _ = Env.loadOrExit(TestEnv.self, from: [:])
        }
    }

    @Test func secretsAreRedacted() throws {
        let env = try Env.load(TestEnv.self, from: ["SITE_URL": "https://a.example", "API_KEY": "sk-live-abcdef"])
        #expect("\(env.apiKey)" == "‹API_KEY redacted›")
        #expect(String(describing: env) .contains("sk-live-abcdef") == false)
    }

    struct Leaky: PrerenderedPage {
        @TaskLocal static var leak: String?
        var meta: PageMeta<TestRoute> { PageMeta(title: "t", description: "d") }
        var content: some HTML { p { Self.leak ?? "fine" } }
        static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
        static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Leaky { Leaky() }
    }

    @Test func aSecretInRenderedHTMLFailsTheBuildAndIsNeverServed() async throws {
        let env = try Env.load(TestEnv.self, from: ["SITE_URL": "https://a.example", "API_KEY": "sk-leak-0042"])
        let site = makeTestSite(pages: [Leaky.self])
        await Leaky.$leak.withValue(env.apiKey.reveal()) {
            let error = await #expect(throws: SiteBuildError.self) {
                try await StaticBuilder(site: site, outputDirectory: scratch()).build()
            }
            #expect(error?.problems == ["/ contains the value of a Secret from Env; secrets must stay server-side"])
            let response = await SiteServer(site: site).respond(method: "GET", path: "/")
            #expect(response.status == 500)
            #expect(!String(decoding: response.body, as: UTF8.self).contains("sk-leak-0042"))
        }
    }
}

// MARK: - Error page

struct FailingPage: OnDemandPage {
    struct Boom: Error, CustomStringConvertible { var description: String { "database password is hunter2" } }
    var meta: PageMeta<TestRoute> { PageMeta(title: "t", description: "d") }
    var content: some HTML { EmptyHTML() }
    static func load(_ route: TestRoute, in context: RequestContext<TestRoute>) throws -> FailingPage { throw Boom() }
}

struct CustomErrorPage: PageContent {
    var meta: PageMeta<TestRoute> { .status(title: "Oops", description: "d") }
    var content: some HTML { Heading("Oops") }
}

func errorSite(error: (any PageContent<TestRoute>)? = CustomErrorPage()) -> Site<TestRoute> {
    Site(
        name: "E", url: "https://e.example", publisher: .organization(name: "E"),
        pages: [TestHome.self, FailingPage.self],
        page: { route in route == .live ? FailingPage.self : TestHome.self },
        layout: TestLayout(), notFound: TestStatus(), error: error
    )
}

@Suite("Error page (item 2)")
struct ErrorPageTests {
    @Test func buildWrites500HTML() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: errorSite(), outputDirectory: out).build()
        let html = try String(contentsOf: out.appending(path: "500.html"), encoding: .utf8)
        #expect(html.contains("<h1>Oops</h1>") && html.contains(#"<meta name="robots" content="noindex">"#))
    }

    @Test func serverRendersItWith500AndHidesTheDetails() async {
        let response = await SiteServer(site: errorSite()).respond(method: "GET", path: "/live/")
        let body = String(decoding: response.body, as: UTF8.self)
        #expect(response.status == 500)
        #expect(response.header("Cache-Control") == "no-store")
        #expect(body.contains("<h1>Oops</h1>"))
        #expect(!body.contains("hunter2"))
    }

    @Test func defaultErrorPageWhenNoneIsGiven() async {
        let response = await SiteServer(site: errorSite(error: nil)).respond(method: "GET", path: "/live/")
        #expect(response.status == 500)
        #expect(String(decoding: response.body, as: UTF8.self).contains("<h1>Something went wrong</h1>"))
    }

    @Test func prebuiltServerServes500HTML() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: errorSite(), outputDirectory: out).build()
        try Data("<p>built 500</p>".utf8).write(to: out.appending(path: "500.html"))
        let response = await (try SiteServer(site: errorSite(), prebuilt: out)).respond(method: "GET", path: "/live/")
        #expect(response.status == 500 && String(decoding: response.body, as: UTF8.self) == "<p>built 500</p>")
    }
}

// MARK: - Cache policy

struct CachedPage: PrerenderedPage {
    @TaskLocal static var policy = CachePolicy.default
    var meta: PageMeta<TestRoute> { PageMeta(title: "Cached", description: "d").cache(Self.policy) }
    var content: some HTML { Heading("Cached") }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> CachedPage { CachedPage() }
}

@Suite("Cache policy (item 4)")
struct CachePolicyTests {
    @Test(arguments: [
        (CachePolicy.default, "public, max-age=0, must-revalidate"),
        (.public(maxAge: .minutes(5)), "public, max-age=300"),
        (.public(maxAge: .minutes(1), sharedMaxAge: .hours(1)), "public, max-age=60, s-maxage=3600"),
        (.private(maxAge: .seconds(30)), "private, max-age=30"),
        (.noStore, "no-store"),
    ])
    func policyReachesEveryOutput(policy: CachePolicy, header: String) async throws {
        try await CachedPage.$policy.withValue(policy) {
            let site = makeTestSite(pages: [CachedPage.self])
            // Development server, with the ETag kept for revalidation.
            await expectHeaders(TestRoute.home, in: site, headers: ["Cache-Control": .equals(header), "ETag": .present])
            // Static host header file and the production server.
            let out = scratch()
            defer { try? FileManager.default.removeItem(at: out) }
            try await StaticBuilder(site: site, outputDirectory: out).build()
            let file = try String(contentsOf: out.appending(path: "_headers"), encoding: .utf8)
            #expect(file.contains("\n/\n  Cache-Control: \(header)\n"))
            #expect(!file.components(separatedBy: "/_skerry/*").first!.contains("Cache-Control"), "no Cache-Control on /*")
            await expectHeaders(TestRoute.home, in: site, server: try SiteServer(site: site, prebuilt: out), headers: ["Cache-Control": .equals(header), "ETag": .present])
        }
    }

    @Test func onDemandDefaultIsPrivate() {
        #expect(CachePolicy.default.headerValue(for: .onDemand) == "private, no-cache")
    }
}

// MARK: - Meta CSP fallback

@Suite("Meta-CSP fallback (item 5)")
struct MetaCSPTests {
    func metaSite() -> Site<TestRoute> {
        var site = makeTestSite()
        site.staticHeaders = .metaFallback
        return site
    }

    @Test func pagesCarryAMetaCSPWithoutFrameAncestors() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: metaSite(), outputDirectory: out).build()
        let html = try String(contentsOf: out.appending(path: "index.html"), encoding: .utf8)
        let csp = #"<meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'none'; style-src 'self'; img-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; upgrade-insecure-requests">"#
        #expect(html.contains(#"<meta charset="UTF-8">"# + csp + #"<meta name="referrer" content="strict-origin-when-cross-origin">"#))
        #expect(!html.contains("frame-ancestors"))
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "_headers").path))
        #expect(report.unappliedHeaders.first == "Content-Security-Policy: frame-ancestors (ignored in <meta>; framing is not blocked)")
        for header in ["Strict-Transport-Security", "X-Content-Type-Options", "Permissions-Policy", "X-Frame-Options", "Cross-Origin-Opener-Policy", "Integrity-Policy", "Cache-Control on pages (host default applies)"] {
            #expect(report.unappliedHeaders.contains(header), "\(header)")
        }
        #expect(!report.unappliedHeaders.contains("Referrer-Policy"))
    }

    @Test func serverAndHeaderFileModeHaveNoMetaCSP() async throws {
        let served = await SiteServer(site: metaSite()).respond(method: "GET", path: "/")
        #expect(!String(decoding: served.body, as: UTF8.self).contains("http-equiv"))
        let report = try await StaticBuilder(site: makeTestSite(), outputDirectory: scratch()).build()
        #expect(report.unappliedHeaders.isEmpty)
    }
}

// MARK: - Header assertions

@Suite("Header assertions (item 6)")
struct HeaderAssertionTests {
    @Test func passesOnMatchingHeaders() async {
        await expectHeaders(TestRoute.home, in: makeTestSite(), headers: strictSecurityHeaders)
        await expectHeaders(TestRoute.home, in: makeTestSite(), headers: [
            "Content-Security-Policy": .contains("script-src 'none'"),
            "Cross-Origin-Embedder-Policy": .absent,
        ])
    }

    @Test func reportsEachMismatch() async {
        let (_, problems) = await headerProblems(TestRoute.live, in: errorSite(), status: 200, headers: [
            "Cache-Control": .equals("public"),
            "ETag": .present,
            "X-Frame-Options": .absent,
        ])
        #expect(problems == [
            "/live/: status is 500, expected 200",
            "/live/: Cache-Control is \"no-store\", expected equal to \"public\"",
            "/live/: ETag is absent, expected present",
            "/live/: X-Frame-Options is \"DENY\", expected absent",
        ])
    }

    @Test func recordsIssues() async {
        await withKnownIssue {
            await expectHeaders(TestRoute.home, in: makeTestSite(), status: 404)
        }
    }
}

// MARK: - Content model (runtime part)

struct NestedLinkPage: PrerenderedPage {
    @TaskLocal static var remoteImage = false
    var meta: PageMeta<TestRoute> { PageMeta(title: "t", description: "d") }
    var content: some HTML {
        if Self.remoteImage {
            Img(src: "https://cdn.example/a.png", alt: "A", width: 10, height: 10)
        } else {
            Link<TestRoute, _>(to: .home) {
                span { ExternalLink("https://example.com") { "inner" } }
            }
        }
    }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> NestedLinkPage { NestedLinkPage() }
}

@Suite("Content model checks at build time (item 7)")
struct ContentModelBuildTests {
    @Test func linkInsideLinkFailsTheBuild() async throws {
        let error = await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: makeTestSite(pages: [NestedLinkPage.self]), outputDirectory: scratch()).build()
        }
        #expect(error?.problems == ["/: a link to https://example.com is inside the link to /; HTML does not allow <a> inside <a>"])
    }

    @Test func remoteImageNeedsACSPException() async throws {
        try await NestedLinkPage.$remoteImage.withValue(true) {
            let error = await #expect(throws: SiteBuildError.self) {
                try await StaticBuilder(site: makeTestSite(pages: [NestedLinkPage.self]), outputDirectory: scratch()).build()
            }
            #expect(error?.problems == ["/: an image loads from https://cdn.example, which the CSP blocks; allow it with SecurityPolicy.allowImages(from:)"])
            var site = makeTestSite(pages: [NestedLinkPage.self])
            site.security = site.security.allowImages(from: "https://cdn.example")
            try await StaticBuilder(site: site, outputDirectory: scratch()).build()
        }
    }

    @Test func imagesTakeAttributesAndADarkVersion() async throws {
        struct Images: PageContent {
            var meta: PageMeta<TestRoute> { .status(title: "t", description: "d") }
            var content: some HTML {
                let light = PublicAsset(source: "a.svg", contentHash: "0", integrity: "x", url: nil)
                let dark = PublicAsset(source: "b.svg", contentHash: "1", integrity: "y", url: nil)
                Img(src: "/a.png", alt: "A", width: 4, height: 3).attributes(.class("logo"))
                Picture(light, alt: "Logo", width: 4, height: 3, sources: [
                    .dark(dark),
                    .narrower(than: .rem(40), light, width: 2, height: 2),
                    .narrower(than: .px(320), light, width: 1, height: 1, dark: dark),
                ]).attributes(.class("themed"))
            }
        }
        let html = try await SiteRenderer(site: makeTestSite()).render(content: Images(), at: nil).html
        #expect(html.contains(#"decoding="async" class="logo">"#))
        #expect(html.contains(#"<picture class="themed"><source media="(width < 320px) and (prefers-color-scheme: dark)""#))
        let media = html.matches(of: #/media="([^"]*)"/#).map { String($0.1) }
        #expect(media == ["(width < 320px) and (prefers-color-scheme: dark)", "(width < 320px)", "(width < 40rem)", "(prefers-color-scheme: dark)"])
        #expect(html.contains(#"alt="Logo" width="4" height="3""#))
    }

    @Test func typedElementsRender() async throws {
        struct Typed: PageContent {
            var meta: PageMeta<TestRoute> { .status(title: "t", description: "d") }
            var content: some HTML {
                ul(.class("x")) {
                    li { "one" }
                    for n in 2...3 { li { "\(n)" } }
                    if true { li("four") }
                }
                ol { li { "a" } }
                Field("Search", name: "q", kind: .search, value: "x<y")
                Field("Again", name: "q")
                Img(src: "/a.png", alt: "An \"a\"", width: 4, height: 3)
            }
        }
        let html = try await SiteRenderer(site: makeTestSite()).render(content: Typed(), at: nil).html
        #expect(html.contains(#"<ul class="x"><li>one</li><li>2</li><li>3</li><li>four</li></ul><ol><li>a</li></ol>"#))
        #expect(html.contains(#"<label for="field-q">Search</label><input id="field-q" name="q" type="search" value="x<y">"#))
        #expect(html.contains(#"<label for="field-q-2">Again</label><input id="field-q-2" name="q" type="text">"#))
        #expect(html.contains(#"<img src="/a.png" alt="An &quot;a&quot;" width="4" height="3" loading="lazy" decoding="async">"#))
    }
}
