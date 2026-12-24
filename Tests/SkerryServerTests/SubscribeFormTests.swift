#if Server
import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import SampleSiteKit
import Skerry
import SkerryActions
import SkerryAssets
@testable import SkerryLive
@testable import SkerryServer
import Synchronization
import Testing

/// The sample's subscribe form over real sockets: the same requests a browser sends, with
/// JavaScript off and through the enhancer, against `dev`'s server and production's.
@Suite("Subscribe form through Hummingbird")
struct SubscribeFormTests {
    enum Mode: String, CaseIterable { case development, production }

    static func environment() throws -> SampleEnv {
        try Env.load(SampleEnv.self, from: ["SESSION_KEY": String(repeating: "k", count: 40), "API_KEY": String(repeating: "a", count: 40), "EDITOR_PASSWORD": "tides-and-lanterns"])
    }

    static func withServer(_ mode: Mode, _ body: @Sendable (Browser) async throws -> Void) async throws {
        var site = makeSampleSite(env: try environment())
        site.imageEncoder = PlaceholderImageEncoder()
        let out = FileManager.default.temporaryDirectory.appending(path: "skerry-server-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        if mode == .development {
            site.stage = .development
            try await run(SiteServer(site: site), body)
        } else {
            site.imageCacheDirectory = out.appending(path: "cache")
            let dist = out.appending(path: "dist")
            try await StaticBuilder(site: site, outputDirectory: dist).build()
            try await run(SiteServer(site: site, prebuilt: dist), body)
        }
    }

    static func run<R>(_ server: SiteServer<R>, _ body: @Sendable (Browser) async throws -> Void) async throws {
        let app = Application(responder: makeResponder(server), configuration: .init(address: .hostname("127.0.0.1", port: 0)))
        try await app.test(.live) { client in
            try await body(Browser(client: client))
        }
    }

    /// Keeps the session cookie between requests.
    final class Browser {
        let client: any TestClientProtocol
        var cookies: [String: String] = [:]

        init(client: any TestClientProtocol) { self.client = client }

        func send(_ method: HTTPRequest.Method, _ uri: String, body: String? = nil, data: Data? = nil, headers extra: [String: String] = [:]) async throws -> (status: Int, headers: HTTPFields, body: String) {
            var headers = HTTPFields()
            if !cookies.isEmpty { headers[.cookie] = cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ") }
            if body != nil || data != nil {
                // What a browser adds to a form post; the test client's Host is `localhost`.
                headers[.contentType] = extra["Content-Type"] ?? "application/x-www-form-urlencoded"
                headers[.origin] = "http://localhost"
            }
            for (name, value) in extra { headers[HTTPField.Name(name)!] = value }
            let response = try await client.executeRequest(uri: uri, method: method, headers: headers, body: data.map { ByteBuffer(data: $0) } ?? body.map { ByteBuffer(string: $0) })
            for cookie in response.headers[values: .setCookie] {
                let pair = cookie.split(separator: ";")[0].split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                cookies[pair[0]] = cookie.contains("Max-Age=0") ? nil : pair[1]
            }
            return (response.status.code, response.headers, String(buffer: response.body))
        }

        static func token(_ html: String) -> String {
            html.firstMatch(of: /name="_token" value="([^"]+)"/).map { String($0.1) } ?? ""
        }
    }

    @Test(arguments: Mode.allCases)
    func theGate(mode: Mode) async throws {
        try await Self.withServer(mode) { browser in
            let page = try await browser.send(.get, "/subscribe/")
            #expect(page.status == 200)
            let token = Browser.token(page.body)
            func post(_ email: String, token: String, extra: String = "") -> String {
                "_action=subscribe&_token=\(token)&website=&email=\(email)\(extra)"
            }

            // Too fast, then as a person would.
            #expect(try await browser.send(.post, "/subscribe/", body: post("fast%40example.com", token: token)).status == 403)
            try await Task.sleep(for: .seconds(4))

            // JavaScript off: an error, then a success, both by Post/Redirect/Get.
            let failed = try await browser.send(.post, "/subscribe/", body: post("ada%40example.com", token: token))
            #expect(failed.status == 303 && failed.headers[.location] == "/subscribe/?error=alreadySubscribed&form=subscribe")
            let shown = try await browser.send(.get, failed.headers[.location] ?? "/")
            #expect(shown.body.contains(#"<p id="form-subscribe-email-error" role="alert">You're already on the list.</p>"#))
            #expect(shown.body.contains(#"aria-describedby="form-subscribe-email-error" autofocus value="ada@example.com">"#))
            let subscribed = try await browser.send(.post, "/subscribe/", body: post("\(mode)%40example.com", token: Browser.token(shown.body)))
            #expect(subscribed.status == 303 && subscribed.headers[.location] == "/subscribe/thanks/")
            #expect(try await browser.send(.get, "/subscribe/thanks/").body.contains("<h1>You're subscribed</h1>"))

            // The same handler, through the enhancer.
            let enhanced = ["X-Enhanced": "1", "Sec-Fetch-Site": "same-origin"]
            let fragment = try await browser.send(.post, "/subscribe/", body: post("\(mode)%40example.com", token: token), headers: enhanced)
            #expect(fragment.status == 422 && fragment.body.hasPrefix("<form ") && fragment.body.contains("You're already on the list."))
            let done = try await browser.send(.post, "/subscribe/", body: post("\(mode)2%40example.com", token: token), headers: enhanced)
            #expect(done.status == 200 && done.headers[HTTPField.Name("X-Location")!] == "/subscribe/thanks/")

            // Refused: another site, no token, a filled honeypot.
            let ok = post("x%40example.com", token: token)
            #expect(try await browser.send(.post, "/subscribe/", body: ok, headers: ["Origin": "https://evil.example"]).status == 403)
            #expect(try await browser.send(.post, "/subscribe/", body: "_action=subscribe&email=x%40example.com").status == 403)
            #expect(try await browser.send(.post, "/subscribe/", body: ok + "&website=spam").status == 303)  // the first, empty value wins
            #expect(try await browser.send(.post, "/subscribe/", body: "website=spam&" + post("y%40example.com", token: token)).status == 403)

            // A burst from one address: the limit counts every post above but the cross-site one.
            var last = 0
            for _ in 0..<4 { last = try await browser.send(.post, "/subscribe/", body: ok, headers: enhanced).status }
            #expect(last == 429)
        }
    }

    /// The JSON door to the same handler, and the page its change drops from the cache.
    @Test(arguments: Mode.allCases)
    func theAPIAndTheCache(mode: Mode) async throws {
        try await Self.withServer(mode) { browser in
            let json = ["Content-Type": "application/json"], key = ["Authorization": "Bearer " + String(repeating: "a", count: 40)]
            func readers() async throws -> (body: String, cache: String?) {
                let page = try await browser.send(.get, "/readers/")
                #expect(page.status == 200)
                return (page.body, page.headers[HTTPField.Name("Cache-Status")!])
            }
            let first = try await readers()
            #expect(first.cache == nil)
            // Development renders every time and only logs what it would keep. Tests that run
            // meanwhile may subscribe people too, so the hit is looked for a few times.
            if mode == .production {
                var hit = false
                for _ in 0..<5 where !hit { hit = try await readers().cache?.hasPrefix("skerry; hit") == true }
                #expect(hit)
            }
            let email = "\(mode)-\(UUID().uuidString.lowercased())@example.com"
            #expect(try await browser.send(.post, "/api/subscribe", body: #"{"email":"\#(email)"}"#, headers: json).status == 401)
            let done = try await browser.send(.post, "/api/subscribe", body: #"{"email":"\#(email)"}"#, headers: json.merging(key) { $1 })
            #expect(done.status == 200 && done.body == #"{"next":"https://fieldnotes.example/subscribe/thanks/"}"#)
            #expect(try await readers().body != first.body)
            let again = try await browser.send(.post, "/api/subscribe", body: #"{"email":"\#(email)"}"#, headers: json.merging(key) { $1 })
            #expect(again.status == 422 && again.body.contains(#""code":"alreadySubscribed","field":"email""#))
            let description = try await browser.send(.get, "/api/openapi.json")
            #expect(description.status == 200 && description.body.contains(#""/api/subscribe""#))
        }
    }

    /// Someone subscribes, and a page that is already open shows it. The stream is still open
    /// when the test ends, so it also shows that a stopping server does not wait for it.
    @Test(arguments: Mode.allCases)
    func anOpenPageFollows(mode: Mode) async throws {
        let stream = Mutex<Task<TestClient.Response, any Error>?>(nil)
        let name = UUID().uuidString.lowercased(), stopping = Mutex(ContinuousClock.now)
        try await Self.withServer(mode) { browser in
            // A connection of its own: the browser's sends one request at a time.
            let listener = TestClient(host: "localhost", port: try #require(browser.client.port), configuration: .init(timeout: .seconds(10)))
            listener.connect()
            #expect(try await browser.send(.get, "/readers/").body.contains("data-sk-live=\"/_skerry/live/readers/\""))
            stream.withLock { $0 = Task {
                let response = try await listener.get("/_skerry/live/readers/")
                try await listener.shutdown()
                return response
            } }
            try await Task.sleep(for: .milliseconds(500))
            let headers = ["Content-Type": "application/json", "Authorization": "Bearer " + String(repeating: "a", count: 40)]
            #expect(try await browser.send(.post, "/api/subscribe", body: #"{"email":"\#(name)@example.com"}"#, headers: headers).status == 200)
            try await Task.sleep(for: .milliseconds(500))
            stopping.withLock { $0 = .now }
        }
        #expect(ContinuousClock.now - stopping.withLock { $0 } < .seconds(5))
        let received = try #require(try await stream.withLock { $0 }?.value)
        #expect(received.status == .ok && received.headers[.contentType] == "text/event-stream; charset=utf-8")
        let counts = String(buffer: received.body ?? ByteBuffer()).matches(of: /<p>(\d+) (?:people|person)/).compactMap { Int($0.1) }
        #expect(counts.count >= 2 && counts.last! > counts[0], "\(counts)")
    }

    /// A browser that leaves gives its place back at once, not when a write to it fails.
    @Test func aClosedPageFreesItsPlace() async throws {
        var site = makeSampleSite(env: try Self.environment())
        site.stage = .development
        let live = LiveUpdates()
        site.live = live
        /// Whether that many pages are listening within two seconds.
        @Sendable func listening(_ count: Int) async throws -> Bool {
            for _ in 0..<200 where live.hub.count != count { try await Task.sleep(for: .milliseconds(10)) }
            return live.hub.count == count
        }
        try await Self.run(SiteServer(site: site)) { browser in
            let port = try #require(browser.client.port)
            let listeners = (0..<5).map { _ in TestClient(host: "localhost", port: port) }
            for listener in listeners {
                listener.connect()
                try await listener.executeAndDontWaitForResponse(TestClient.Request("/_skerry/live/readers/", method: .get, headers: [:]))
            }
            #expect(try await listening(5))
            for (index, listener) in listeners.enumerated() {
                try await listener.shutdown()
                #expect(try await listening(4 - index))
            }
        }
    }

    /// Phase 3c: one rule on a page, a form and a JSON call, a photo, and signing out.
    @Test(arguments: Mode.allCases)
    func theAccount(mode: Mode) async throws {
        try await Self.withServer(mode) { browser in
            // Signed out: the page and a post to it go to sign in, and the API says no.
            let refused = try await browser.send(.get, "/account/")
            #expect(refused.status == 307 && refused.headers[.location] == "/sign-in/")
            #expect(try await browser.send(.post, "/account/", body: "_action=sign-out").headers[.location] == "/sign-in/")
            let key = ["Authorization": "Bearer " + String(repeating: "a", count: 40), "Content-Type": "application/json"]
            #expect(try await browser.send(.post, "/api/sign-out", body: "{}", headers: key).status == 403)

            let form = try await browser.send(.get, "/sign-in/")
            try await Task.sleep(for: .seconds(4))
            let signedIn = try await browser.send(.post, "/sign-in/", body: "_action=sign-in&_token=\(Browser.token(form.body))&password=tides-and-lanterns")
            #expect(signedIn.status == 303 && signedIn.headers[.location] == "/account/")
            let account = try await browser.send(.get, "/account/")
            #expect(account.status == 200 && account.body.contains("Signed in as Ada Example."))

            func upload(_ bytes: Int, headers: [String: String] = [:]) async throws -> (status: Int, headers: HTTPFields, body: String) {
                let token = Browser.token(try await browser.send(.get, "/account/").body)
                try await Task.sleep(for: .seconds(4))
                var data = Data("--XX\r\nContent-Disposition: form-data; name=\"_action\"\r\n\r\nset-photo\r\n--XX\r\nContent-Disposition: form-data; name=\"_token\"\r\n\r\n\(token)\r\n--XX\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"harbour.png\"\r\nContent-Type: image/png\r\n\r\n".utf8)
                data += [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + Data(count: bytes - 8) + Data("\r\n--XX--\r\n".utf8)
                return try await browser.send(.post, "/account/", data: data, headers: ["Content-Type": "multipart/form-data; boundary=XX"].merging(headers) { $1 })
            }
            // Bigger than any other body may be, and within the field's 2 MB.
            let saved = try await upload(1_500_000)
            #expect(saved.status == 303 && saved.headers[.location] == "/account/")
            #expect(try await browser.send(.get, "/account/").body.contains("Your photo: harbour.png (PNG, 1464.8 KB)."))
            let tooLarge = try await upload(8_000_000, headers: ["X-Enhanced": "1"])
            #expect(tooLarge.status == 422 && tooLarge.body.contains("Photo can be at most 2 MB."))

            let last = try await browser.send(.get, "/account/").body
            let token = last.matches(of: /name="_action" value="([^"]+)"><input type="hidden" name="_token" value="([^"]+)"/).first { $0.1 == "sign-out" }?.2 ?? ""
            let signedOut = try await browser.send(.post, "/account/", body: "_action=sign-out&_token=\(token)")
            #expect(signedOut.status == 303 && signedOut.headers[.location] == "/")
            #expect(signedOut.headers[HTTPField.Name("Clear-Site-Data")!] == #""cache", "cookies", "storage""#)
            #expect(browser.cookies.isEmpty)
            #expect(try await browser.send(.get, "/account/").status == 307)
        }
    }

    @Test func aBodyOverTheLimitIsRefused() async throws {
        try await Self.withServer(.development) { browser in
            let status = try await browser.send(.post, "/subscribe/", body: String(repeating: "x", count: (1 << 20) + 1)).status
            #expect(status == 413, "got \(status)")
        }
    }

    @Test func productionRefusesToStartWithoutAKey() async throws {
        // The password is shared by every sample site in the process, so leaving it out here
        // would sign out the tests running alongside. Only the session key is missing.
        var site = makeSampleSite(env: try Env.load(SampleEnv.self, from: ["EDITOR_PASSWORD": "tides-and-lanterns"]))
        site.imageEncoder = PlaceholderImageEncoder()
        let out = FileManager.default.temporaryDirectory.appending(path: "skerry-server-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        site.imageCacheDirectory = out.appending(path: "cache")
        try await StaticBuilder(site: site, outputDirectory: out.appending(path: "dist")).build()
        #expect(throws: SiteBuildError.self) { try SiteServer(site: site, prebuilt: out.appending(path: "dist")) }
    }
}
#endif
