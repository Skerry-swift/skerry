import Foundation
@testable import Skerry
@testable import SkerryActions
import Synchronization
import Testing

enum TestTag: CacheTag { case item(String), all }

struct CachedTestPage: OnDemandPage {
    /// What one test's pages do; passed by task-local so tests can run at once.
    final class Behavior: Sendable {
        let renders = Atomic(0)
        /// While true, a render that has started does not finish.
        let isHeld = Atomic(false)
        let load: @Sendable (RequestContext<TestRoute>) -> Void
        init(_ load: @escaping @Sendable (RequestContext<TestRoute>) -> Void) { self.load = load }
    }
    @TaskLocal static var behavior = Behavior { _ in }

    let render: Int
    var meta: PageMeta<TestRoute> { PageMeta(title: "Cached", description: "d") }
    var content: some HTML { Heading("Cached"); p { "render \(render)" } }

    static func load(_ route: TestRoute, in context: RequestContext<TestRoute>) async throws -> CachedTestPage {
        let behavior = behavior
        let render = behavior.renders.add(1, ordering: .relaxed).newValue
        while behavior.isHeld.load(ordering: .acquiring) { try await Task.sleep(for: .milliseconds(5)) }
        behavior.load(context)
        return CachedTestPage(render: render)
    }
}

@Suite("Route caching")
struct RouteCacheTests {
    func serve(
        stage: Stage = .production, rules: @escaping @Sendable (TestRoute) -> CacheRule? = { _ in nil },
        _ load: @escaping @Sendable (RequestContext<TestRoute>) -> Void, _ body: (SiteServer<TestRoute>, CachedTestPage.Behavior) async throws -> Void
    ) async throws {
        var site = makeTestSite(pages: [CachedTestPage.self])
        site.stage = stage
        site.cacheRules = rules
        site.cacheProvider = MemoryRouteCache()
        let server = SiteServer(site: site), behavior = CachedTestPage.Behavior(load)
        try await CachedTestPage.$behavior.withValue(behavior) { try await body(server, behavior) }
    }

    func get(_ server: SiteServer<TestRoute>, _ path: String = "/live/", query: String? = nil, headers: [String: String] = [:]) async -> (html: String, response: ServedResponse) {
        let response = await server.respond(method: "GET", path: path, query: query, headers: headers)
        return (String(decoding: response.body, as: UTF8.self), response)
    }

    static let kept: @Sendable (RequestContext<TestRoute>) -> Void = { $0.cache.set(maxAge: .minutes(5), tags: [TestTag.item("live")]) }

    @Test func pagesAreNotCachedUnlessTheyAsk() async throws {
        try await serve({ _ in }) { server, _ in
            #expect(await get(server).html.contains("render 1"))
            #expect(await get(server).html.contains("render 2"))
        }
    }

    @Test func aCachedPageIsReusedWithItsHeadersAndETag() async throws {
        try await serve(Self.kept) { server, _ in
            let first = await get(server), second = await get(server)
            #expect(second.html == first.html && second.html.contains("render 1"))
            #expect(first.response.header("Cache-Status") == nil && second.response.header("Cache-Status")?.hasPrefix("skerry; hit; ttl=") == true)
            #expect(second.response.header("Content-Security-Policy") == first.response.header("Content-Security-Policy"))
            #expect(second.response.header("Cache-Control") == "private, no-cache")
            let etag = try #require(second.response.header("ETag"))
            #expect(await get(server, headers: ["If-None-Match": etag]).response.status == 304)
            #expect(await server.respond(method: "HEAD", path: "/live/").body.isEmpty)
            // Parameters the route does not have share the copy; other routes have their own.
            #expect(await get(server, query: "utm_source=x").html.contains("render 1"))
            #expect(await get(server, "/items/x/").html.contains("render 2"))
        }
    }

    @Test func invalidatingATagDropsItsPagesOnly() async throws {
        try await serve({ context in
            if case .item(let id) = context.route { context.cache.set(maxAge: .minutes(5), tags: [TestTag.item(id), TestTag.all]) }
        }) { server, _ in
            #expect(await get(server, "/items/a/").html.contains("render 1"))
            #expect(await get(server, "/items/b/").html.contains("render 2"))
            try await server.cache.invalidate(TestTag.item("a"))
            #expect(await get(server, "/items/a/").html.contains("render 3"))
            #expect(await get(server, "/items/b/").html.contains("render 2"))
            try await server.cache.invalidate(TestTag.all)
            #expect(await get(server, "/items/b/").html.contains("render 4"))
        }
    }

    @Test func aPageThatWasRenderingDuringAnInvalidationIsNotKept() async throws {
        try await serve(Self.kept) { server, behavior in
            behavior.isHeld.store(true, ordering: .releasing)
            async let slow = get(server)
            try await until { behavior.renders.load(ordering: .relaxed) == 1 }
            try await server.cache.invalidate(TestTag.item("live"))
            behavior.isHeld.store(false, ordering: .releasing)
            #expect(await slow.html.contains("render 1"))
            #expect(await get(server).html.contains("render 2"))
        }
    }

    @Test(arguments: ["cookie", "header", "headers", "query", "address", "session", "prefetch"])
    func aPageThatReadsTheRequestIsNeverShared(what: String) async throws {
        try await serve({ context in
            context.cache.set(maxAge: .minutes(5))
            switch what {
            case "cookie": _ = context.request.cookie("user")
            case "header": _ = context.request.header("Accept-Language")
            case "headers": _ = context.request.headers
            case "query": _ = context.request.query
            case "address": _ = context.request.clientAddress
            case "session": _ = context.session
            default: _ = context.isPrefetch
            }
        }) { server, _ in
            #expect(await get(server, headers: ["Cookie": "user=ada"]).html.contains("render 1"))
            #expect(await get(server).html.contains("render 2"))
        }
    }

    @Test func aFormIsNeverShared() async throws {
        let action = Action<JoinInput, JoinError>("join") { _, _ in .redirect(to: TestRoute.home) }
        try await FormTestPage.$action.withValue(action) {
            var site = makeTestSite(pages: [FormTestPage.self])
            site.stage = .production
            site.actions = [action]
            site.cacheRules = { _ in CacheRule(maxAge: .minutes(5)) }
            let provider = MemoryRouteCache()
            site.cacheProvider = provider
            #expect(await get(SiteServer(site: site), "/").response.status == 200)
            #expect(provider.count == 0)
        }
    }

    @Test func aStalePageIsSentWhileOneRequestRefreshesIt() async throws {
        try await serve({ $0.cache.set(maxAge: .minutes(10), staleWhileRevalidate: .hours(1)) }) { server, behavior in
            #expect(await get(server).html.contains("render 1"))
            // Put back as if it had been stored 20 minutes ago.
            let provider = server.cache.provider
            let page = try #require(try await provider.page(for: "/live/"))
            try await provider.store(Skerry.CachedPage(
                headers: page.headers, body: page.body, lastModified: page.lastModified, stored: Date(timeIntervalSinceNow: -1200),
                maxAge: page.maxAge, staleWhileRevalidate: page.staleWhileRevalidate, tags: page.tags
            ), for: "/live/")
            behavior.isHeld.store(true, ordering: .releasing)
            for _ in 0..<5 { #expect(await get(server).html.contains("render 1")) }
            behavior.isHeld.store(false, ordering: .releasing)
            try await until { await get(server).html.contains("render 2") }
            #expect(behavior.renders.load(ordering: .relaxed) == 2)
        }
    }

    /// Waits for something that happens in the background, however slow the machine is.
    func until(_ condition: () async -> Bool) async throws {
        for _ in 0..<2000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("it did not happen within 20 seconds")
    }

    @Test func rulesApplyByRouteAndThePageWins() async throws {
        try await serve(rules: { route in if case .item = route { CacheRule(maxAge: .minutes(1)) } else { nil } }, { context in
            if context.route == .item(id: "own") { context.cache.set(maxAge: .seconds(0)) }
        }) { server, _ in
            #expect(await get(server, "/items/a/").html.contains("render 1"))
            #expect(await get(server, "/items/a/").html.contains("render 1"))
            #expect(await get(server, "/items/own/").html.contains("render 2"))
            #expect(await get(server, "/items/own/").html.contains("render 3"))
        }
    }

    @Test func developmentRendersEveryTime() async throws {
        try await serve(stage: .development, Self.kept) { server, _ in
            #expect(await get(server).html.contains("render 1"))
            #expect(await get(server).html.contains("render 2"))
        }
    }

    @Test func memoryStaysUnderItsLimit() {
        let cache = MemoryRouteCache(maxBytes: 10_000)
        func page(_ size: Int) -> Skerry.CachedPage {
            Skerry.CachedPage(headers: [], body: Data(count: size), lastModified: nil, stored: Date(), maxAge: 1, staleWhileRevalidate: 0, tags: [])
        }
        for n in 0..<9 { cache.store(page(1000), for: "\(n)") }
        _ = cache.page(for: "0")
        for n in 9..<12 { cache.store(page(1000), for: "\(n)") }
        #expect(cache.count <= 10 && cache.page(for: "0") != nil && cache.page(for: "1") == nil && cache.page(for: "11") != nil)
        cache.store(page(20_000), for: "huge")
        #expect(cache.page(for: "huge") == nil && cache.page(for: "11") != nil)
    }
}

@Suite("Actions as an API")
struct ActionsAPITests {
    let key = String(repeating: "a", count: 40)

    func browse(
        api: APIAccess = .bearer, protection: Protection = .standard, enabled: Bool = true, handler: Action<JoinInput, JoinError>.Handler? = nil,
        _ body: (Visitor, ActionsState) async throws -> Void
    ) async throws {
        let action = Action<JoinInput, JoinError>("join", protection: protection, api: api, handler: handler ?? { input, context in
            if input.email == "taken@example.com" { throw JoinError.taken }
            let caller = switch context.auth {
            case .anonymous: "anonymous"
            case .session: "session"
            case .bearer(let token): token.subject
            }
            return .redirect(to: TestRoute.home, returning: ["caller": caller, "email": input.email])
        })
        var site = makeTestSite(pages: [FormTestPage.self], url: "https://test.example")
        site.stage = .production
        site.actions = [action]
        site.sessionKey = Secret(key: "SESSION_KEY", value: String(repeating: "k", count: 40))
        if enabled { site.actionsAPI = ActionsAPI(keys: ["app": Secret(key: "API_KEY", value: key), "other": Secret(key: "OTHER", value: String(repeating: "b", count: 40))]) }
        let visitor = Visitor(SiteServer(site: site))
        try await FormTestPage.$action.withValue(action) { try await body(visitor, site.actionsExtension.state) }
    }

    static let good = #"{"email":"new@example.com","password":"correct horse","note":"hi","terms":true}"#

    func call(_ visitor: Visitor, _ body: String = good, bearer: String? = nil, headers: [String: String] = [:]) async -> (status: Int, body: String, response: ServedResponse) {
        var all = ["Content-Type": "application/json"]
        if let bearer { all["Authorization"] = "Bearer " + bearer }
        let response = await visitor.send("POST", "/api/join", body: body, headers: all.merging(headers) { $1 })
        return (response.status, Visitor.html(response), response)
    }

    @Test func aBearerCallReachesTheFormsHandlerWithoutACSRFToken() async throws {
        try await browse { visitor, _ in
            let done = await call(visitor, bearer: key)
            #expect(done.status == 200 && done.body == #"{"data":{"caller":"app","email":"new@example.com"},"next":"https://test.example/"}"#)
            #expect(done.response.header("Cache-Control") == "no-store" && done.response.header("Set-Cookie") == nil)
            // Cookies change nothing, even with another site's Origin, since no browser attaches the token.
            _ = await visitor.send("GET", "/")
            #expect(await call(visitor, bearer: key, headers: ["Origin": "https://evil.example"]).body.contains(#""caller":"app""#))
        }
    }

    @Test func aCookieCallNeedsTheTokenAndTheOrigin() async throws {
        try await browse(api: .anonymous) { visitor, state in
            _ = await visitor.send("GET", "/")
            let refused = await call(visitor)
            #expect(refused.status == 403 && refused.body.contains(#""code":"form.expired""#))
            // The form's own token is for the page, not for the API.
            let formToken = Visitor.token(await visitor.send("GET", "/"))
            #expect(await call(visitor, headers: ["X-CSRF-Token": formToken]).status == 403)

            let cookies = visitor.server.site.actionsExtension.cookies(stage: .production)
            let session = try #require(cookies.session(in: RequestInfo(method: "GET", headers: ["cookie": visitor.cookies.map { "\($0.key)=\($0.value)" }.joined()]), now: Date()))
            let token = FormToken(action: "join", path: "/api/join", session: session).make(issued: Int(Date().timeIntervalSince1970) - 10, signer: cookies.signer)
            #expect(await call(visitor, headers: ["X-CSRF-Token": token, "Sec-Fetch-Site": "cross-site"]).status == 403)
            #expect(await call(visitor, headers: ["X-CSRF-Token": token]).body.contains(#""caller":"session""#))
            // A dead cookie does not turn into an anonymous call.
            visitor.cookies = ["__Host-skerry-session": "x.y"]
            #expect(await call(visitor).status == 403)
        }
    }

    @Test func aWrongTokenNeverFallsBack() async throws {
        try await browse(api: .anonymous) { visitor, _ in
            let wrong = await call(visitor, bearer: "nope")
            #expect(wrong.status == 401 && wrong.response.header("WWW-Authenticate") == #"Bearer error="invalid_token""#)
            #expect(await call(visitor, headers: ["Authorization": "Basic YTpi"]).status == 401)
            for _ in 0..<30 { _ = await call(visitor, bearer: "nope") }
            #expect(await call(visitor, bearer: "nope").status == 429)
            #expect(await call(visitor, bearer: key).status == 200)
        }
    }

    @Test func accessIsPerAction() async throws {
        try await browse(api: .bearer) { visitor, _ in
            #expect(await call(visitor).status == 401)
        }
        try await browse(api: .anonymous) { visitor, _ in
            #expect(await call(visitor).body.contains(#""caller":"anonymous""#))
            #expect(await call(visitor, headers: ["Origin": "https://evil.example"]).status == 403)
        }
        try await browse(api: .none) { visitor, _ in
            #expect(await call(visitor, bearer: key).status == 404)
            #expect(!Visitor.html(await visitor.send("GET", "/api/openapi.json")).contains("join"))
        }
        // Without site.actionsAPI there is nothing there.
        try await browse(enabled: false) { visitor, _ in
            #expect(await call(visitor, bearer: key).status == 405)
            #expect(await visitor.send("GET", "/api/openapi.json").status == 404)
        }
    }

    @Test(arguments: [
        (#"{"email":"nope","password":"long-enough","terms":true}"#, 422, "email.malformed", "email"),
        (#"{"password":"long-enough","terms":true}"#, 422, "email.missing", "email"),
        (#"{"email":null,"password":"long-enough","terms":true}"#, 422, "email.missing", "email"),
        (#"{"email":5,"password":"long-enough","terms":true}"#, 422, "email.malformed", "email"),
        (#"{"email":["a@b.co"],"password":"long-enough","terms":true}"#, 422, "email.malformed", "email"),
        (#"{"email":"a@b.co","password":"short","terms":true}"#, 422, "password.tooShort", "password"),
        (#"{"email":"a@b.co","password":"long-enough","terms":false}"#, 422, "terms.missing", "terms"),
        (#"{"email":"a@b.co","password":"long-enough","terms":"on"}"#, 422, "terms.malformed", "terms"),
        (#"{"email":"taken@example.com","password":"long-enough","terms":true}"#, 422, "taken", "email"),
        (#"{"email":"a@b.co","website":"spam"}"#, 400, "unknownField", "website"),
        ("[1]", 400, "badRequest", nil), ("{", 400, "badRequest", nil),
    ] as [(String, Int, String, String?)])
    func theSameValidationAnswersAsProblems(body: String, status: Int, code: String, field: String?) async throws {
        try await browse { visitor, _ in
            let answer = await call(visitor, body, bearer: key)
            #expect(answer.status == status && answer.response.header("Content-Type") == "application/problem+json")
            #expect(answer.body.contains("\"code\":\"\(code)\"") && (field == nil || answer.body.contains("\"field\":\"\(field!)\"")), "\(answer.body)")
        }
    }

    @Test func eachKeyHasItsOwnRateLimit() async throws {
        try await browse(protection: Protection(limit: 2)) { visitor, _ in
            for expected in [200, 200, 429] { #expect(await call(visitor, bearer: key).status == expected) }
            #expect(await call(visitor, bearer: key).response.header("Retry-After") == "600")
            #expect(await call(visitor, bearer: String(repeating: "b", count: 40)).status == 200)
        }
    }

    @Test func otherMethodsAndTypes() async throws {
        try await browse { visitor, _ in
            #expect(await call(visitor, bearer: key, headers: ["Content-Type": "text/plain"]).status == 415)
            #expect(await visitor.send("GET", "/api/join").header("Allow") == "POST")
            #expect(await visitor.send("POST", "/api/nope", body: "{}").status == 404)
        }
        try await browse(handler: { _, _ in throw CancellationError() }) { visitor, _ in
            let failed = await call(visitor, bearer: key)
            #expect(failed.status == 500 && !failed.body.contains("Cancellation"))
        }
    }

    @Test func theDescriptionMatchesTheFieldsAndErrors() async throws {
        try await browse(api: .anonymous) { visitor, _ in
            let response = await visitor.send("GET", "/api/openapi.json")
            #expect(response.header("Content-Type") == "application/json")
            let root = try #require(try JSONSerialization.jsonObject(with: response.body) as? [String: Any])
            #expect(root["openapi"] as? String == "3.1.0")
            let post = try #require(((root["paths"] as? [String: Any])?["/api/join"] as? [String: Any])?["post"] as? [String: Any])
            #expect((post["security"] as? [Any])?.count == 2)
            let text = Visitor.html(response)
            #expect(text.contains(#""email":{"format":"email","maxLength":254,"minLength":1,"title":"Email address","type":"string"}"#))
            #expect(text.contains(#""password":{"maxLength":200,"minLength":8,"title":"Password","type":"string","writeOnly":true}"#))
            #expect(text.contains(#""terms":{"const":true,"title":"I agree","type":"boolean"}"#))
            #expect(text.contains(#""required":["email","password","terms"]"#))
            for code in ["taken", "busy", "email.missing", "note.tooLong"] { #expect(text.contains("\"\(code)\""), "\(code)") }
        }
    }

    @Test func shortKeysAndBadPathsAreProblems() {
        #expect(ActionsAPI(keys: ["a": Secret(key: "API_KEY", value: "short")]).problems.count == 1)
        #expect(ActionsAPI(path: "api", keys: [:]).problems.count == 1)
    }
}
