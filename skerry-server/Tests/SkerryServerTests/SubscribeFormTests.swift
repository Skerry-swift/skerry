import Foundation
import Hummingbird
import HummingbirdTesting
import HTTPTypes
import SampleSiteKit
import Skerry
import SkerryActions
import SkerryAssets
@testable import SkerryServer
import Testing

/// The sample's subscribe form over real sockets: the same requests a browser sends, with
/// JavaScript off and through the enhancer, against `dev`'s server and production's.
@Suite("Subscribe form through Hummingbird")
struct SubscribeFormTests {
    enum Mode: String, CaseIterable { case development, production }

    static func environment() throws -> SampleEnv {
        try Env.load(SampleEnv.self, from: ["SESSION_KEY": String(repeating: "k", count: 40), "API_KEY": String(repeating: "a", count: 40)])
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

        func send(_ method: HTTPRequest.Method, _ uri: String, body: String? = nil, headers extra: [String: String] = [:]) async throws -> (status: Int, headers: HTTPFields, body: String) {
            var headers = HTTPFields()
            if !cookies.isEmpty { headers[.cookie] = cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ") }
            if body != nil {
                // What a browser adds to a form post; the test client's Host is `localhost`.
                headers[.contentType] = extra["Content-Type"] ?? "application/x-www-form-urlencoded"
                headers[.origin] = "http://localhost"
            }
            for (name, value) in extra { headers[HTTPField.Name(name)!] = value }
            let response = try await client.executeRequest(uri: uri, method: method, headers: headers, body: body.map { ByteBuffer(string: $0) })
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

    @Test func aBodyOverTheLimitIsRefused() async throws {
        try await Self.withServer(.development) { browser in
            let status = try await browser.send(.post, "/subscribe/", body: String(repeating: "x", count: (1 << 20) + 1)).status
            #expect(status == 413, "got \(status)")
        }
    }

    @Test func productionRefusesToStartWithoutAKey() async throws {
        var site = makeSampleSite(env: try Env.load(SampleEnv.self, from: [:]))
        site.imageEncoder = PlaceholderImageEncoder()
        let out = FileManager.default.temporaryDirectory.appending(path: "skerry-server-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        site.imageCacheDirectory = out.appending(path: "cache")
        try await StaticBuilder(site: site, outputDirectory: out.appending(path: "dist")).build()
        #expect(throws: SiteBuildError.self) { try SiteServer(site: site, prebuilt: out.appending(path: "dist")) }
    }
}
