import Foundation
@testable import Skerry
@testable import SkerryActions
import Synchronization
import Testing

struct JoinInput: FormInput {
    var email = ""
    var password = ""
    var note = ""
    var terms = false

    static let fields: [FormField<Self>] = [
        .email("Email address", name: "email", \.email),
        .password("Password", name: "password", \.password, minLength: 8, autocomplete: "new-password"),
        .multiline("Note", name: "note", \.note, required: false),
        .checkbox("I agree", name: "terms", \.terms, required: true),
    ]
}

enum JoinError: String, FormError {
    case taken, busy

    var message: String {
        switch self {
        case .taken: "That address <is> taken."
        case .busy: "Come back later."
        }
    }

    var field: String? { self == .taken ? "email" : nil }
}

struct FormTestPage: OnDemandPage {
    let session: Session?
    let action: Action<JoinInput, JoinError>

    @TaskLocal static var action = Action<JoinInput, JoinError>("join") { _, _ in .redirect(to: TestRoute.home) }

    var meta: PageMeta<TestRoute> { PageMeta(title: "Join", description: "d") }
    var content: some HTML {
        Heading("Join")
        p { "user: \(session?["user"] ?? "none")" }
        Form(action, submit: "Join")
    }
    static func load(_ route: TestRoute, in context: RequestContext<TestRoute>) -> FormTestPage {
        FormTestPage(session: context.session, action: action)
    }
}

/// Browses a site as one visitor: keeps cookies, and reads forms from the HTML.
final class Visitor {
    let server: SiteServer<TestRoute>
    let base: String
    var cookies: [String: String] = [:]
    var address = "192.0.2.1"
    var setCookies: [String] = []

    init(_ server: SiteServer<TestRoute>, base: String = "") {
        self.server = server
        self.base = base
    }

    func send(_ method: String, _ path: String, query: String? = nil, body: String = "", headers: [String: String] = [:]) async -> ServedResponse {
        var all = ["Host": "test.example"]
        if !cookies.isEmpty { all["Cookie"] = cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ") }
        if method == "POST" { all["Content-Type"] = "application/x-www-form-urlencoded" }
        all.merge(headers) { $1 }
        let response = await server.respond(method: method, path: path, query: query, headers: all, body: Data(body.utf8), clientAddress: address)
        setCookies = response.headers.filter { $0.0 == "Set-Cookie" }.map(\.1)
        for cookie in setCookies {
            let pair = cookie.split(separator: ";")[0].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            cookies[pair[0]] = cookie.contains("Max-Age=0") ? nil : pair[1]
        }
        return response
    }

    /// Follows a `Location` as a browser would.
    func follow(_ response: ServedResponse) async -> ServedResponse {
        let parts = (response.header("Location") ?? "").split(separator: "?", maxSplits: 1).map(String.init)
        return await send("GET", parts.first ?? "", query: parts.count > 1 ? parts[1] : nil)
    }

    static func token(_ response: ServedResponse) -> String {
        html(response).firstMatch(of: /name="_token" value="([^"]+)"/).map { String($0.1) } ?? ""
    }

    static func html(_ response: ServedResponse) -> String { String(decoding: response.body, as: UTF8.self) }

    static let good = "email=new%40example.com&password=correct+horse&note=hi&terms=on"
}

@Suite("Forms and actions")
struct ActionsTests {
    final class Log: Sendable {
        let inputs = Mutex<[JoinInput]>([])
        let time = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        func advance(_ seconds: Double) { time.withLock { $0 += seconds } }
    }

    let log = Log()

    func action(_ protection: Protection = .standard, handler: Action<JoinInput, JoinError>.Handler? = nil) -> Action<JoinInput, JoinError> {
        let log = log
        return Action("join", protection: protection, handler: handler ?? { input, context in
            if input.email == "taken@example.com" { throw JoinError.taken }
            if input.email == "boom@example.com" { throw CancellationError() }
            log.inputs.withLock { $0.append(input) }
            context.session.rotate()
            context.session["user"] = input.email
            return .redirect(to: TestRoute.item(id: "a b"))
        })
    }

    func site(_ action: Action<JoinInput, JoinError>, url: String = "https://test.example", stage: Stage = .production) -> Site<TestRoute> {
        var site = makeTestSite(pages: [FormTestPage.self], url: url)
        site.stage = stage
        site.actions = [action]
        site.sessionKey = Secret(key: "SESSION_KEY", value: String(repeating: "k", count: 40))
        let log = log
        site.actionsExtension.state.now = { log.time.withLock { $0 } }
        return site
    }

    func browse(
        _ protection: Protection = .standard, url: String = "https://test.example", base: String = "", stage: Stage = .production,
        handler: Action<JoinInput, JoinError>.Handler? = nil, _ body: (Visitor) async throws -> Void
    ) async throws {
        let action = action(protection, handler: handler)
        let visitor = Visitor(SiteServer(site: site(action, url: url, stage: stage)), base: base)
        try await FormTestPage.$action.withValue(action) { try await body(visitor) }
    }

    /// Opens the form, waits as a person would, and returns its token.
    func open(_ visitor: Visitor, wait: Double = 10) async -> String {
        let token = Visitor.token(await visitor.send("GET", visitor.base + "/"))
        log.advance(wait)
        return token
    }

    var accepted: Int { log.inputs.withLock { $0.count } }

    @Test func theFormHasLabelsConstraintsAndAToken() async throws {
        try await browse { visitor in
            let page = await visitor.send("GET", "/")
            let html = Visitor.html(page)
            #expect(html.contains(#"<form id="form-join" method="post" action="/" data-sk-form="join">"#))
            #expect(html.contains(#"<label for="form-join-email">Email address</label><input type="email" id="form-join-email" name="email" required maxlength="254" autocomplete="email">"#))
            #expect(html.contains(#"<input type="password" id="form-join-password" name="password" required minlength="8" maxlength="200" autocomplete="new-password">"#))
            #expect(html.contains(#"<textarea id="form-join-note" name="note" maxlength="5000"></textarea>"#))
            #expect(html.contains(#"<input type="checkbox" id="form-join-terms" name="terms" required>"#))
            #expect(!html.contains("role=\"alert\"") && !html.contains(" autofocus"))
            #expect(!Visitor.token(page).isEmpty)
            #expect(page.header("Cache-Control") == "no-store")
            #expect(page.header("ETag") == nil)
            #expect(visitor.setCookies.count == 1)
            #expect(visitor.setCookies[0].hasPrefix("__Host-skerry-session=") && visitor.setCookies[0].hasSuffix("; Path=/; Max-Age=43200; HttpOnly; SameSite=Lax; Secure"))
            // A second visit keeps the session.
            _ = await visitor.send("GET", "/")
            #expect(visitor.setCookies.isEmpty)
        }
    }

    @Test func theEnhancerIsTheOnlyScriptTheCSPAllows() async throws {
        try await browse { visitor in
            let page = await visitor.send("GET", "/")
            let html = Visitor.html(page)
            #expect(html.contains("<script>" + FormEnhancer.source + "</script>"))
            #expect(html.components(separatedBy: "<script").count == 3)  // JSON-LD and the enhancer
            #expect(page.header("Content-Security-Policy")?.contains("script-src '\(FormEnhancer.script.hash)';") == true)
            #expect(FormEnhancer.source.utf8.count < 1100)
            // Every other page still allows none.
            let other = await SiteServer(site: makeTestSite()).respond(method: "GET", path: "/")
            #expect(other.header("Content-Security-Policy")?.contains("script-src 'none'") == true)
        }
    }

    @Test func theEnhancerCountsTowardTheJSBudget() async throws {
        let action = action()
        try await FormTestPage.$action.withValue(action) {
            var site = site(action)
            guard case .page(let page) = try await SiteRenderer(site: site).render(.home) else { return }
            #expect(page.scriptWeights.map(\.name) == ["form enhancer"] && page.scriptWeights[0].size.bytes > 0)
            #expect(page.contentModelProblems.isEmpty)
            site.budgets = Budgets(overrides: [.route(.home, js: .kb(0), reason: "no scripts here")])
            guard case .page(let strict) = try await SiteRenderer(site: site).render(.home) else { return }
            #expect(strict.contentModelProblems.contains { $0.contains("of JS (form enhancer), over its") })
        }
    }

    @Test func aGoodPostRunsTheActionAndRedirects() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let before = visitor.cookies
            let response = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&website=&" + Visitor.good)
            #expect(response.status == 303 && response.header("Location") == "/items/a%20b/")
            #expect(response.header("Cache-Control") == "no-store")
            let input = log.inputs.withLock { $0 }.first
            #expect(input?.email == "new@example.com" && input?.password == "correct horse" && input?.note == "hi" && input?.terms == true)
            #expect(visitor.cookies != before)
            #expect(Visitor.html(await visitor.send("GET", "/")).contains("user: new@example.com"))
            // The session id rotated, so the old form is dead.
            #expect(await visitor.send("POST", "/", body: "_action=join&_token=\(token)&" + Visitor.good).status == 403)
            #expect(accepted == 1)
        }
    }

    @Test func aTypedErrorIsAnnouncedFocusedAndKeepsTheValues() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let post = "_action=join&_token=\(token)&email=taken%40example.com&password=secret-password&note=%3Cb%3Ehello&terms=on"
            let response = await visitor.send("POST", "/", body: post)
            #expect(response.status == 303 && response.header("Location") == "/?error=taken&form=join")
            #expect(response.header("Location")?.contains("example.com") == false)
            let page = await visitor.follow(response)
            let html = Visitor.html(page)
            #expect(html.contains(#"aria-invalid="true" aria-describedby="form-join-email-error" autofocus value="taken@example.com">"#))
            #expect(html.contains(#"<p id="form-join-email-error" role="alert">That address &lt;is&gt; taken.</p>"#))
            #expect(html.contains("&lt;b&gt;hello</textarea>") || html.contains("&lt;b>hello</textarea>"))
            #expect(html.contains(#"name="terms" required checked>"#))
            #expect(!html.contains("secret-password"))
            #expect(html.components(separatedBy: "autofocus").count == 3)  // the field, and the enhancer's selector
            // The correction can follow at once: the form keeps the first copy's age.
            let again = await visitor.send("POST", "/", body: "_action=join&_token=\(Visitor.token(page))&" + Visitor.good)
            #expect(again.header("Location") == "/items/a%20b/")
        }
    }

    @Test func theFlashIsShownOnceAndErrorsComeFromAnAllowlist() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let response = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&email=taken%40example.com&password=long-enough&terms=on")
            #expect(Visitor.html(await visitor.follow(response)).contains("value=\"taken@example.com\""))
            let reloaded = Visitor.html(await visitor.follow(response))
            #expect(reloaded.contains("role=\"alert\"") && !reloaded.contains("taken@example.com"))
            for query in ["error=%3Cscript%3E&form=join", "error=nope", "error=email.nope", "error=nope.missing", "error=taken&form=other"] {
                let html = Visitor.html(await visitor.send("GET", "/", query: query))
                #expect(!html.contains("role=\"alert\"") && !html.contains("nope"), "\(query)")
            }
            #expect(Visitor.html(await visitor.send("GET", "/", query: "error=busy")).contains(#"<p id="form-join-error" role="alert" tabindex="-1" autofocus>Come back later.</p>"#))
        }
    }

    @Test(arguments: [
        ("email=nope&password=long-enough&terms=on", "email.malformed"),
        ("email=a%40b..c&password=long-enough&terms=on", "email.malformed"),
        ("email=+&password=long-enough&terms=on", "email.missing"),
        ("email=a%40b.co&password=short&terms=on", "password.tooShort"),
        ("email=a%40b.co&password=long-enough", "terms.missing"),
        ("email=a%40b.co&password=long-enough&terms=on&note=" + String(repeating: "x", count: 5001), "note.tooLong"),
    ])
    func theServerChecksTheConstraintsAgain(fields: String, code: String) async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let response = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&" + fields)
            #expect(response.header("Location") == "/?error=\(code)&form=join")
            #expect(Visitor.html(await visitor.follow(response)).contains("role=\"alert\""))
            #expect(accepted == 0)
        }
    }

    @Test func crossSitePostsAreRefused() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let body = "_action=join&_token=\(token)&" + Visitor.good
            for headers in [
                ["Origin": "https://evil.example"], ["Origin": "null"], ["Origin": "https://test.example.evil.example"],
                ["Origin": "https://test.example:8443"], ["Sec-Fetch-Site": "cross-site"], ["Sec-Fetch-Site": "same-site"],
                ["Origin": "https://test.example", "Sec-Fetch-Site": "cross-site"],
                ["Origin": "https://evil.example", "X-Enhanced": "1"],
            ] {
                #expect(await visitor.send("POST", "/", body: body, headers: headers).status == 403, "\(headers)")
            }
            #expect(accepted == 0)
            #expect(await visitor.send("POST", "/", body: body, headers: ["Origin": "https://test.example", "Sec-Fetch-Site": "same-origin"]).status == 303)
            #expect(accepted == 1)
        }
    }

    @Test func aPostNeedsATokenMadeForThisVisitorAndForm() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            func post(_ token: String?, by visitor: Visitor) async -> Int {
                await visitor.send("POST", "/", body: "_action=join&" + (token.map { "_token=\($0)&" } ?? "") + Visitor.good).status
            }
            #expect(await post(nil, by: visitor) == 403)
            #expect(await post("", by: visitor) == 403)
            #expect(await post("1799999990." + token.split(separator: ".")[1], by: visitor) == 403)
            // Someone else's token, and a visitor whose browser sends no cookie.
            let other = Visitor(visitor.server)
            #expect(await post(token, by: other) == 403)
            _ = await other.send("GET", "/")
            #expect(await post(token, by: other) == 403)
            // A token for another page or action.
            let session = try #require(visitor.server.site.actionsExtension.cookies(stage: .production).session(
                in: RequestInfo(method: "GET", headers: ["cookie": visitor.cookies.map { "\($0.key)=\($0.value)" }.joined()]), now: log.time.withLock { $0 }))
            let signer = visitor.server.site.actionsExtension.signer
            let issued = 1_800_000_000
            #expect(await post(FormToken(action: "join", path: "/missing/", session: session).make(issued: issued, signer: signer), by: visitor) == 403)
            #expect(await post(FormToken(action: "leave", path: "/", session: session).make(issued: issued, signer: signer), by: visitor) == 403)
            #expect(accepted == 0)
            #expect(await post(FormToken(action: "join", path: "/", session: session).make(issued: issued, signer: signer), by: visitor) == 303)
        }
    }

    @Test func anOldFormAsksToBeSentAgain() async throws {
        try await browse { visitor in
            let token = await open(visitor, wait: 13 * 3600)
            let response = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&" + Visitor.good)
            #expect(response.status == 403 && Visitor.html(response).contains("expired"))
            #expect(accepted == 0)
        }
    }

    @Test func aTamperedSessionIsIgnored() async throws {
        try await browse { visitor in
            _ = await visitor.send("GET", "/")
            let forged = Data(#"{"c":1800000000,"i":"x","v":{"user":"admin"}}"#.utf8).base64URL
            let mac = visitor.cookies["__Host-skerry-session"]!.split(separator: ".")[1]
            visitor.cookies["__Host-skerry-session"] = forged + "." + mac
            #expect(Visitor.html(await visitor.send("GET", "/")).contains("user: none"))
        }
    }

    @Test func aFilledHoneypotIsRefused() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            #expect(Visitor.html(await visitor.send("GET", "/")).contains(#"<input id="form-join-website" name="website" type="text" tabindex="-1" autocomplete="off">"#))
            #expect(await visitor.send("POST", "/", body: "_action=join&_token=\(token)&website=http%3A%2F%2Fspam&" + Visitor.good).status == 403)
            #expect(accepted == 0)
        }
    }

    @Test func aTooFastPostIsRefused() async throws {
        try await browse { visitor in
            let token = await open(visitor, wait: 1)
            let body = "_action=join&_token=\(token)&" + Visitor.good
            #expect(await visitor.send("POST", "/", body: body).status == 403)
            #expect(accepted == 0)
            log.advance(5)
            #expect(await visitor.send("POST", "/", body: body).status == 303)
        }
    }

    @Test func aBurstIsRefusedPerAddress() async throws {
        try await browse(Protection(limit: 3, per: .seconds(60))) { visitor in
            let token = await open(visitor)
            let body = "_action=join&_token=\(token)&email=taken%40example.com&password=long-enough&terms=on"
            var statuses: [Int] = []
            for _ in 0..<5 { statuses.append(await visitor.send("POST", "/", body: body).status) }
            #expect(statuses == [303, 303, 303, 429, 429])
            #expect(await visitor.send("POST", "/", body: body).header("Retry-After") == "60")
            visitor.address = "192.0.2.2"
            #expect(await visitor.send("POST", "/", body: body).status == 303)
            visitor.address = "192.0.2.1"
            log.advance(61)
            #expect(await visitor.send("POST", "/", body: body).status == 303)
        }
    }

    @Test func theLimitedAddress() {
        func client(_ address: String?, _ forwarded: String? = nil, proxies: Int = 0) -> String {
            RateLimiter.client(RequestInfo(method: "POST", headers: forwarded.map { ["X-Forwarded-For": $0] } ?? [:], clientAddress: address), trustedProxies: proxies)
        }
        #expect(client("192.0.2.1") == "192.0.2.1")
        #expect(client("::ffff:192.0.2.1") == "192.0.2.1")
        #expect(client("2001:db8:1:2:3::4") == client("2001:db8:1:2:ffff::9"))
        #expect(client("2001:db8:1:2::4") != client("2001:db8:1:3::4"))
        #expect(client("10.0.0.1", "203.0.113.9") == "10.0.0.1")
        #expect(client("10.0.0.1", "1.1.1.1, 203.0.113.9", proxies: 1) == "203.0.113.9")
        #expect(client("10.0.0.1", "1.1.1.1, 203.0.113.9, 10.0.0.2", proxies: 2) == "203.0.113.9")
        #expect(client(nil) == "unknown")
    }

    @Test func enhancedPostsGetTheSameFormOrALocation() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let enhanced = ["X-Enhanced": "1", "Origin": "https://test.example", "Sec-Fetch-Site": "same-origin"]
            let failed = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&email=taken%40example.com&password=secret-password&terms=on", headers: enhanced)
            let html = Visitor.html(failed)
            #expect(failed.status == 422 && failed.header("X-Form") == "join" && failed.header("Content-Type") == "text/html; charset=utf-8")
            #expect(html.hasPrefix(#"<form id="form-join""#) && html.hasSuffix("</form>") && !html.contains("<script"))
            #expect(html.contains("role=\"alert\">That address") && html.contains("autofocus value=\"taken@example.com\"") && !html.contains("secret-password"))
            #expect(visitor.setCookies.isEmpty)
            // The same markup as the page without JavaScript.
            let plain = await visitor.follow(await visitor.send("POST", "/", body: "_action=join&_token=\(token)&email=taken%40example.com&password=secret-password&terms=on"))
            #expect(Visitor.html(plain).contains(html))
            // The swapped-in form works.
            let done = await visitor.send("POST", "/", body: "_action=join&_token=\(Visitor.token(failed))&" + Visitor.good, headers: enhanced)
            #expect(done.status == 200 && done.header("X-Location") == "/items/a%20b/" && done.body.isEmpty)
            #expect(accepted == 1)
        }
    }

    @Test func enhancedRefusalsExplainThemselvesInTheForm() async throws {
        try await browse(Protection(limit: 2)) { visitor in
            let enhanced = ["X-Enhanced": "1"]
            let token = await open(visitor, wait: 1)
            let fast = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&" + Visitor.good, headers: enhanced)
            #expect(fast.status == 403 && Visitor.html(fast).contains("That was very quick.") && Visitor.html(fast).contains("value=\"new@example.com\""))
            log.advance(5)
            let expired = await visitor.send("POST", "/", body: "_action=join&_token=x&" + Visitor.good, headers: enhanced)
            #expect(expired.status == 403 && Visitor.html(expired).contains("has expired") && !Visitor.token(expired).isEmpty)
            let limited = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&" + Visitor.good, headers: enhanced)
            #expect(limited.status == 429 && Visitor.html(limited).contains("Too many attempts."))
            #expect(accepted == 0)
        }
    }

    @Test func anUnexpectedErrorShowsNoDetails() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let body = "_action=join&_token=\(token)&email=boom%40example.com&password=long-enough&terms=on"
            let plain = await visitor.send("POST", "/", body: body)
            #expect(plain.status == 500 && !Visitor.html(plain).contains("Cancellation"))
            let enhanced = await visitor.send("POST", "/", body: body, headers: ["X-Enhanced": "1"])
            #expect(enhanced.status == 500 && Visitor.html(enhanced).contains("Something went wrong."))
        }
    }

    @Test func signingOutClearsTheSession() async throws {
        try await browse(handler: { _, context in
            context.session.signOut()
            return .redirect(to: TestRoute.home)
        }) { visitor in
            let token = await open(visitor)
            let response = await visitor.send("POST", "/", body: "_action=join&_token=\(token)&" + Visitor.good)
            #expect(response.status == 303 && response.header("Clear-Site-Data") == #""cache", "cookies", "storage""#)
            #expect(visitor.cookies.isEmpty)
        }
    }

    @Test func sessionsExpireAndRenew() async throws {
        try await browse { visitor in
            _ = await visitor.send("GET", "/")
            log.advance(7 * 3600)
            _ = await visitor.send("GET", "/")
            #expect(visitor.setCookies.count == 1)
            let renewed = visitor.cookies
            log.advance(5.5 * 3600)
            _ = await visitor.send("GET", "/")
            #expect(visitor.cookies == renewed)
            log.advance(12 * 3600)
            let site = visitor.server.site
            let request = RequestInfo(method: "GET", headers: ["cookie": "__Host-skerry-session=" + renewed["__Host-skerry-session"]!])
            #expect(RequestContext(site: site, route: .home, request: request).session == nil)
        }
    }

    @Test func otherPostsAreNotActions() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            #expect(await visitor.send("POST", "/", body: "_action=nope&_token=\(token)").status == 400)
            #expect(await visitor.send("POST", "/", body: "%zz").status == 400)
            #expect(await visitor.send("POST", "/", body: "{}", headers: ["Content-Type": "application/json"]).status == 415)
            #expect(await visitor.send("POST", "/", body: "{}", headers: ["Content-Type": "text/plain"]).status == 415)
            #expect(await visitor.send("POST", "/nowhere/", body: "_action=join").status == 405)
            #expect(await visitor.send("PUT", "/", body: "_action=join").status == 405)
            let plain = await SiteServer(site: makeTestSite()).respond(method: "POST", path: "/")
            #expect(plain.status == 405)
        }
    }

    @Test func formsWorkUnderABasePath() async throws {
        try await browse(url: "https://user.github.io/repo", base: "/repo") { visitor in
            let page = await visitor.send("GET", "/repo/")
            #expect(Visitor.html(page).contains(#"method="post" action="/repo/""#))
            log.advance(10)
            let token = Visitor.token(page)
            let failed = await visitor.send("POST", "/repo/", body: "_action=join&_token=\(token)&email=x&password=long-enough&terms=on")
            #expect(failed.header("Location") == "/repo/?error=email.malformed&form=join")
            let enhanced = await visitor.send("POST", "/repo/", body: "_action=join&_token=\(token)&" + Visitor.good, headers: ["X-Enhanced": "1"])
            #expect(enhanced.header("X-Location") == "/repo/items/a%20b/")
        }
    }

    @Test func developmentCookiesWorkOverPlainHTTP() async throws {
        try await browse(stage: .development) { visitor in
            _ = await visitor.send("GET", "/")
            #expect(visitor.setCookies[0].hasPrefix("skerry-session=") && !visitor.setCookies[0].contains("Secure"))
        }
    }

    @Test func longValuesAreLeftOutOfTheCookieOnly() async throws {
        try await browse { visitor in
            let token = await open(visitor)
            let body = "_action=join&_token=\(token)&email=taken%40example.com&password=long-enough&terms=on&note=" + String(repeating: "n", count: 4500)
            let html = Visitor.html(await visitor.follow(await visitor.send("POST", "/", body: body)))
            #expect(html.contains("value=\"taken@example.com\"") && !html.contains("nnnn"))
            #expect(Visitor.html(await visitor.send("POST", "/", body: body, headers: ["X-Enhanced": "1"])).contains(String(repeating: "n", count: 4500)))
        }
    }

    @Test func aFormOnAPrerenderedPageFailsTheBuild() async throws {
        struct Static: PrerenderedPage {
            var meta: PageMeta<TestRoute> { PageMeta(title: "Join", description: "d") }
            var content: some HTML { Heading("Join"); Form(FormTestPage.action, submit: "Join") }
            static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
            static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Static { Static() }
        }
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        do {
            try await StaticBuilder(site: makeTestSite(pages: [Static.self]), outputDirectory: out).build()
            Issue.record("the build passed")
        } catch let error as SiteBuildError {
            #expect(error.problems.contains { $0.contains("make the page an OnDemandPage") })
        }
    }

    @Test func mistakesAreReported() async throws {
        enum Bad: String, FormError {
            case typo
            var message: String { "" }
            var field: String? { "emial" }
        }
        let bad = Action<JoinInput, Bad>("Bad Name") { _, _ in .redirect(to: TestRoute.home) }
        var site = site(action())
        site.actions = [action(), action(), bad]
        site.sessionKey = Secret(key: "SESSION_KEY", value: "short")
        let problems = site.actionsExtension.problems(stage: .production, serving: false)
        #expect(problems.contains { $0.contains("2 actions named join") })
        #expect(problems.contains { $0.contains("needs a name of lowercase") })
        #expect(problems.contains { $0.contains("names the field emial") })
        #expect(problems.contains { $0.contains("at least 32 characters") })
        site.actions = [action()]
        site.sessionKey = nil
        #expect(site.actionsExtension.problems(stage: .production, serving: false).isEmpty)
        #expect(site.actionsExtension.problems(stage: .development, serving: true).isEmpty)
        #expect(site.actionsExtension.problems(stage: .production, serving: true).contains { $0.contains("needs site.sessionKey") })
        // An action the site does not list.
        site.actions = []
        guard case .page(let page) = try await SiteRenderer(site: site).render(.home) else { return }
        #expect(page.contentModelProblems.contains { $0.contains("site.actions does not list") })
    }
}
