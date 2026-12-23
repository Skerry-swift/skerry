import Foundation
@testable import Skerry
@testable import SkerryActions
import Synchronization
import Testing

struct TestUser: Sendable { let name: String, isAdmin: Bool }
enum TestUserKey: ContextKey { typealias Value = TestUser }
extension VisitorContext { var testUser: TestUser? { values[TestUserKey.self] } }
extension Requirement {
    static let signedIn = Requirement("signed in") { $0.testUser != nil }
    static let admin = Requirement("an admin", otherwise: .forbidden) { $0.testUser?.isAdmin == true }
}

/// `/` signs in, `/live/` is for signed-in visitors, `/items/admin/` for admins, and
/// `/items/<id>/` is open.
struct RulePage: OnDemandPage {
    struct Setup: Sendable {
        var signIn = Action<JoinInput, JoinError>("join") { input, context in
            context.session["user"] = input.email
            return .redirect(to: TestRoute.live)
        }
        var act = Action<NoInput, NoFailure>("act", api: .anonymous, requires: [.signedIn]) { _, context in
            .redirect(to: TestRoute.home, returning: context.testUser?.name)
        }
        var cache = false
        var policy = CachePolicy.default
        var readsUser = true
        var breadcrumbs = false
    }
    @TaskLocal static var setup = Setup()

    let route: TestRoute, user: String, setup: Setup
    var meta: PageMeta<TestRoute> {
        let meta = PageMeta<TestRoute>(title: "Page \(route.path)", description: "d").cache(setup.policy)
        return setup.breadcrumbs ? meta.breadcrumbs() : meta
    }
    var content: some HTML {
        Heading("Rules")
        p { "user: \(user)" }
        if setup.breadcrumbs { Breadcrumbs() }
        if route == .home { Form(setup.signIn, submit: "Go") }
        if route == .live, !setup.cache, !setup.breadcrumbs { Form(setup.act, submit: "Act") }
    }
    static func load(_ route: TestRoute, in context: RequestContext<TestRoute>) -> RulePage {
        if setup.cache { context.cache.set(maxAge: .minutes(5)) }
        return RulePage(route: route, user: setup.readsUser ? context.testUser?.name ?? "none" : "unread", setup: setup)
    }
}

@Suite("Middleware and requirements")
struct MiddlewareTests {
    final class Count: Sendable { let runs = Atomic(0) }

    func browse(
        _ setup: RulePage.Setup = .init(), signIn: Bool = false, configure: (inout Site<TestRoute>) -> Void = { _ in }, _ body: (Visitor, Count) async throws -> Void
    ) async throws {
        let count = Count()
        var site = makeTestSite(pages: [RulePage.self], url: "https://test.example")
        site.actions = [setup.signIn, setup.act]
        site.sessionKey = Secret(key: "SESSION_KEY", value: String(repeating: "k", count: 40))
        site.actionsAPI = ActionsAPI(keys: ["app": Secret(key: "API_KEY", value: String(repeating: "a", count: 40))])
        site.middleware = [{ context in
            count.runs.add(1, ordering: .relaxed)
            guard let name = context.session?["user"] ?? context.accessToken?.subject, name != "app" else { return }
            context.values[TestUserKey.self] = TestUser(name: name, isAdmin: name.hasPrefix("admin"))
        }]
        site.requirements = { route in
            switch route {
            case .live: [.signedIn]
            case .item("admin"): [.signedIn, .admin]
            default: []
            }
        }
        if signIn { site.signIn = { _ in .home } }
        configure(&site)
        try await RulePage.$setup.withValue(setup) { try await body(Visitor(SiteServer(site: site)), count) }
    }

    /// Signs in by hand, so a test does not wait out a form.
    func signIn(_ visitor: Visitor, as name: String) {
        var session = Session(now: Date())
        session["user"] = name
        visitor.cookies["__Host-skerry-session"] = visitor.server.site.actionsExtension.cookies(stage: .production).sealed(session)
    }

    /// The phase 3c gate: one rule, three ways in.
    @Test func oneRuleRefusesASignedOutVisitorOnAPageAFormAndAJSONCall() async throws {
        try await browse(signIn: true) { visitor, _ in
            let page = await visitor.send("GET", "/live/")
            #expect(page.status == 307 && page.header("Location") == "/" && page.header("Cache-Control") == "no-store")
            let post = await visitor.send("POST", "/live/", body: "_action=act")
            #expect(post.status == 303 && post.header("Location") == "/")
            let enhanced = await visitor.send("POST", "/live/", body: "_action=act", headers: ["X-Enhanced": "1"])
            #expect(enhanced.status == 200 && enhanced.header("X-Location") == "/")
            let call = await visitor.send("POST", "/api/act", body: "{}", headers: ["Content-Type": "application/json"])
            #expect(call.status == 401 && Visitor.html(call).contains(#""code":"unauthorized""#))

            signIn(visitor, as: "ada")
            let open = await visitor.send("GET", "/live/")
            #expect(open.status == 200 && Visitor.html(open).contains("user: ada"))
            // The button needs no fill time.
            #expect(await visitor.send("POST", "/live/", body: "_action=act&_token=\(Visitor.token(open))").header("Location") == "/")
            let page2 = await visitor.server.respond(method: "GET", path: "/live/", headers: [:])
            #expect(page2.status == 307)
        }
    }

    @Test func anActionsOwnRequirementHoldsOnAnOpenPage() async throws {
        var setup = RulePage.Setup()
        setup.act = Action("act", requires: [.admin]) { _, _ in .redirect(to: TestRoute.home) }
        try await browse(setup) { visitor, _ in
            signIn(visitor, as: "ada")
            let token = Visitor.token(await visitor.send("GET", "/live/"))
            #expect(await visitor.send("POST", "/live/", body: "_action=act&_token=\(token)").status == 403)
            // Without a token the answer says nothing about the rule.
            #expect(Visitor.html(await visitor.send("POST", "/live/", body: "_action=act")).contains("expired"))
        }
    }

    @Test func withoutASignInPageTheAnswerIsPlain() async throws {
        try await browse { visitor, _ in
            #expect(await visitor.send("GET", "/live/").status == 401)
            #expect(await visitor.send("HEAD", "/live/").status == 401)
            signIn(visitor, as: "ada")
            #expect(await visitor.send("GET", "/items/admin/").status == 403)
            signIn(visitor, as: "admin-eve")
            #expect(await visitor.send("GET", "/items/admin/").status == 200)
        }
        // A sign-in page that itself needs signing in does not send people in circles.
        try await browse(configure: { $0.signIn = { _ in .live } }) { visitor, _ in
            #expect(await visitor.send("GET", "/live/").status == 401)
        }
    }

    @Test func aBearerCallsCookiesReachNeitherMiddlewareNorHandler() async throws {
        try await browse { visitor, _ in
            signIn(visitor, as: "ada")
            let headers = ["Content-Type": "application/json", "Authorization": "Bearer " + String(repeating: "a", count: 40)]
            #expect(await visitor.send("POST", "/api/act", body: "{}", headers: headers).status == 403)
        }
    }

    @Test func middlewareCanAnswerAndItsErrorsStayPrivate() async throws {
        for (error, status) in [(PageError.notFound, 404), (.redirect(to: TestRoute.home, permanent: false), 307), (.forbidden, 403)] {
            try await browse(configure: { $0.middleware = [{ _ in throw error }] }) { visitor, _ in
                #expect(await visitor.send("GET", "/items/a/").status == status)
            }
        }
        struct Leaky: Error { let detail = "db-password" }
        try await browse(configure: { $0.middleware = [{ _ in throw Leaky() }] }) { visitor, _ in
            for response in [
                await visitor.send("GET", "/items/a/"), await visitor.send("POST", "/live/", body: "_action=act"),
                await visitor.send("POST", "/api/act", body: "{}", headers: ["Content-Type": "application/json"]),
            ] { #expect(response.status == 500 && !Visitor.html(response).contains("db-password")) }
        }
    }

    @Test func itRunsOncePerRequestAndNotForFiles() async throws {
        try await browse { visitor, count in
            _ = await visitor.send("GET", "/items/a/")
            #expect(count.runs.load(ordering: .relaxed) == 1)
            _ = await visitor.send("GET", "/robots.txt")
            _ = await visitor.send("GET", "/nope/")
            #expect(count.runs.load(ordering: .relaxed) == 1)
        }
    }

    @Test func aPageThatReadsAValueIsNeverSharedAndRulesRunBeforeTheCache() async throws {
        var setup = RulePage.Setup()
        setup.cache = true
        try await browse(setup) { visitor, _ in
            signIn(visitor, as: "ada")
            #expect(Visitor.html(await visitor.send("GET", "/items/a/")).contains("user: ada"))
            visitor.cookies = [:]
            #expect(Visitor.html(await visitor.send("GET", "/items/a/")).contains("user: none"))
        }
        setup.readsUser = false
        setup.policy = .public(maxAge: .minutes(5))
        try await browse(setup) { visitor, _ in
            signIn(visitor, as: "ada")
            // Not everyone may open it, so no shared cache may keep it.
            #expect(await visitor.send("GET", "/live/").header("Cache-Control") == "private, no-cache")
            #expect(await visitor.send("GET", "/live/").header("Cache-Status")?.hasPrefix("skerry; hit") == true)
            #expect(await visitor.send("GET", "/items/a/").header("Cache-Control") == "public, max-age=300")
            visitor.cookies = [:]
            #expect(await visitor.send("GET", "/live/").status == 401)
        }
    }

    @Test func aPrerenderedRouteCannotHaveRequirements() async throws {
        var site = makeTestSite()
        site.requirements = { $0 == .home ? [.signedIn] : [] }
        let out = FileManager.default.temporaryDirectory.appending(path: "skerry-3c-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        do {
            try await StaticBuilder(site: site, outputDirectory: out).build()
            Issue.record("the build passed")
        } catch let error as SiteBuildError {
            #expect(error.problems.contains { $0.contains("/ needs a visitor who is signed in, but it is prerendered") })
        }
        #expect(await SiteServer(site: site).respond(method: "GET", path: "/").status == 500)
    }

    @Test func breadcrumbsLeaveOutWhatTheVisitorMayNotOpen() async throws {
        var setup = RulePage.Setup()
        setup.breadcrumbs = true
        try await browse(setup, configure: { $0.requirements = { $0 == .home ? [.signedIn] : [] } }) { visitor, _ in
            #expect(!Visitor.html(await visitor.send("GET", "/items/a/")).contains("Page /</a>"))
            signIn(visitor, as: "ada")
            #expect(Visitor.html(await visitor.send("GET", "/items/a/")).contains("Page /</a>"))
        }
    }

    @Test func secretsCompare() {
        let secret = Secret(key: "K", value: "correct horse")
        #expect(secret.matches("correct horse") && !secret.matches("correct hors") && !secret.matches(""))
    }
}
