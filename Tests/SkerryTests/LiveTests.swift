import Foundation
@testable import Skerry
@testable import SkerryActions
@testable import SkerryLive
import Synchronization
import Testing

/// Two live parts and one that is not, showing what a test's `State` holds.
struct LivePageContent: OnDemandPage {
    final class State: Sendable {
        let renders = Atomic(0)
        let text = Mutex("one")
        let other = Mutex("other")
        let load: @Sendable (RequestContext<TestRoute>) throws -> Void
        init(_ load: @escaping @Sendable (RequestContext<TestRoute>) throws -> Void) { self.load = load }
    }
    @TaskLocal static var state = State { _ in }

    let text: String, other: String
    var meta: PageMeta<TestRoute> { PageMeta(title: "Live", description: "d") }
    var content: some HTML {
        Heading("Live")
        p { "still \(text)" }
        Live(TestTag.item("a")) { Section { Heading("Part"); p { text } } }
        Live(TestTag.item("b"), announced: true) { p { other } }
    }

    static func load(_ route: TestRoute, in context: RequestContext<TestRoute>) throws -> LivePageContent {
        state.renders.add(1, ordering: .relaxed)
        try state.load(context)
        return LivePageContent(text: state.text.withLock { $0 }, other: state.other.withLock { $0 })
    }
}

/// What the browser would see of one event.
struct StreamEvent: Equatable { var name = "", id = "", data = "" }

/// Reads a response's stream as `EventSource` does.
final class StreamReader {
    private var iterator: AsyncStream<Data>.Iterator
    init(_ response: ServedResponse) throws { iterator = try #require(response.events).makeAsyncIterator() }

    /// The events of the next piece, empty for a heartbeat; nil at the end.
    func next() async -> [StreamEvent]? {
        guard let data = await iterator.next() else { return nil }
        return Self.parse(String(decoding: data, as: UTF8.self))
    }

    static func parse(_ text: String) -> [StreamEvent] {
        text.components(separatedBy: "\n\n").compactMap { block in
            var event = StreamEvent(), lines: [String] = []
            for line in block.split(whereSeparator: \.isNewline) {
                if line.hasPrefix("event: ") { event.name = String(line.dropFirst(7)) }
                if line.hasPrefix("id: ") { event.id = String(line.dropFirst(4)) }
                if line.hasPrefix("data: ") { lines.append(String(line.dropFirst(6))) }
            }
            event.data = lines.joined(separator: "\n")
            return event.name.isEmpty ? nil : event
        }
    }
}

@Suite("Live updates")
struct LiveTests {
    func serve(
        _ change: (inout Site<TestRoute>) -> Void = { _ in }, load: @escaping @Sendable (RequestContext<TestRoute>) throws -> Void = { _ in },
        _ body: (SiteServer<TestRoute>, LivePageContent.State) async throws -> Void
    ) async throws {
        var site = makeTestSite(pages: [LivePageContent.self])
        site.stage = .production
        site.cacheProvider = MemoryRouteCache()
        site.live = LiveUpdates()
        change(&site)
        let state = LivePageContent.State(load)
        try await LivePageContent.$state.withValue(state) { try await body(SiteServer(site: site), state) }
    }

    func open(_ server: SiteServer<TestRoute>, _ path: String = "/_skerry/live/live/", headers: [String: String] = [:], method: String = "GET") async -> ServedResponse {
        await server.respond(method: method, path: path, headers: headers)
    }

    @Test func thePageIsCompleteAndSaysWhereToListen() async throws {
        try await serve { server, _ in
            let response = await server.respond(method: "GET", path: "/live/")
            let html = String(decoding: response.body, as: UTF8.self)
            #expect(html.matches(of: /<div id="sk-live-[0-9a-f]{8}" data-sk-live="\/_skerry\/live\/live\/" data-sk-v="[0-9a-f]{16}"/).count == 2, "\(html)")
            #expect(html.contains("<h2>Part</h2><p>one</p>") && html.contains("aria-live=\"polite\"><p>other</p>"))
            #expect(html.components(separatedBy: "new EventSource").count == 2)
            #expect(response.header("Content-Security-Policy")?.contains("script-src '\(LiveScript.script.hash)'") == true)
        }
    }

    @Test func aChangeSendsOnlyThePartsItChanged() async throws {
        try await serve { server, state in
            let html = String(decoding: await server.respond(method: "GET", path: "/live/").body, as: UTF8.self)
            let response = await open(server), stream = try StreamReader(response)
            #expect(response.header("Content-Type") == "text/event-stream; charset=utf-8" && response.header("Cache-Control") == "no-store")
            #expect(response.header("Content-Length") == nil)
            let first = try #require(await stream.next())
            // The versions the page has already, so the browser changes nothing.
            #expect(first.count == 2 && first.allSatisfy { html.contains("id=\"\($0.name)\"") && html.contains("data-sk-v=\"\($0.id)\"") })

            state.text.withLock { $0 = "two" }
            try await server.cache.invalidate(TestTag.item("a"))
            let update = try #require(await stream.next())
            #expect(update.count == 1 && update[0].name == first[0].name && update[0].id != first[0].id)
            #expect(update[0].data == "\n<section><h2>Part</h2><p>two</p></section>")
        }
    }

    @Test func theStreamStartsWithWhatChangedSinceThePage() async throws {
        try await serve(load: { $0.cache.set(maxAge: .minutes(5)) }) { server, state in
            _ = await server.respond(method: "GET", path: "/live/")
            state.text.withLock { $0 = "newer" }
            // Still the cached page, and still the current parts.
            #expect(String(decoding: await server.respond(method: "GET", path: "/live/").body, as: UTF8.self).contains("one"))
            let stream = try StreamReader(await open(server))
            #expect(await stream.next()?.first?.data.contains("newer") == true)
        }
    }

    @Test func otherTagsAndUnchangedContentSendNothing() async throws {
        try await serve({ $0.live?.heartbeat = .milliseconds(300) }) { server, state in
            let stream = try StreamReader(await open(server))
            _ = await stream.next()
            state.text.withLock { $0 = "two" }
            try await server.cache.invalidate(TestTag.all)
            #expect(await stream.next() == [])
            #expect(state.renders.load(ordering: .relaxed) == 1)
            try await server.cache.invalidate(TestTag.item("b"))
            // The page was rendered for `b`, and what changed is sent whatever its tag.
            #expect(await stream.next()?.count == 1)
            try await server.cache.invalidate(TestTag.item("b"))
            #expect(await stream.next() == [])
        }
    }

    @Test func aBurstBecomesOneUpdate() async throws {
        try await serve { server, state in
            let stream = try StreamReader(await open(server))
            _ = await stream.next()
            for number in 1...50 {
                state.text.withLock { $0 = "number \(number)." }
                try await server.cache.invalidate(TestTag.item("a"))
            }
            #expect(await stream.next()?.first?.data.contains("number 50.") == true)
            #expect(state.renders.load(ordering: .relaxed) == 2)
        }
    }

    @Test(arguments: [false, true])
    func visitorsShareARenderingOnlyWhenItIsTheSameForAll(isPersonal: Bool) async throws {
        try await serve(load: { context in
            guard isPersonal else { return }
            let name = context.request.cookie("name") ?? ""
            LivePageContent.state.text.withLock { $0 = name }
        }) { server, state in
            var streams: [StreamReader] = []
            for number in 0..<10 { streams.append(try StreamReader(await open(server, headers: ["Cookie": "name=v\(number)."]))) }
            for (number, stream) in streams.enumerated() {
                let first = await stream.next()
                #expect(first?.first?.data.contains(isPersonal ? "<p>v\(number).</p>" : "<p>one</p>") == true)
            }
            #expect(isPersonal ? state.renders.load(ordering: .relaxed) >= 10 : state.renders.load(ordering: .relaxed) <= 2)
        }
    }

    @Test func accessIsCheckedForEveryUpdate() async throws {
        final class Door: Sendable { let isOpen = Atomic(true) }
        let door = Door()
        try await serve({ site in
            site.middleware = [{ _ in if !door.isOpen.load(ordering: .relaxed) { throw PageError.forbidden } }]
        }) { server, _ in
            let stream = try StreamReader(await open(server))
            #expect(await stream.next()?.count == 2)
            door.isOpen.store(false, ordering: .relaxed)
            try await server.cache.invalidate(TestTag.item("a"))
            #expect(await stream.next() == nil)
            #expect(await open(server).status == 403)
        }
    }

    @Test func connectionsAreLimitedAndGivenBack() async throws {
        try await serve({ $0.live = LiveUpdates(maxConnections: 2) }) { server, _ in
            let hub = try #require(server.site.live).hub
            do {
                let first = await open(server), second = await open(server)
                #expect(first.status == 200 && second.status == 200)
                #expect(await open(server).status == 503)
                #expect(hub.count == 2)
                withExtendedLifetime((first, second)) {}
            }
            for _ in 0..<200 where hub.count > 0 { try await Task.sleep(for: .milliseconds(5)) }
            #expect(hub.count == 0)
            #expect(await open(server).status == 200)
        }
    }

    @Test func whatHasNoStreamIsRefused() async throws {
        try await serve { server, _ in
            #expect(await open(server, headers: ["Sec-Fetch-Site": "cross-site"]).status == 403)
            #expect(await open(server, "/_skerry/live/nowhere/at/all/").status == 404)
            #expect(await open(server, method: "HEAD").events == nil)
        }
        // A site without the setting, and a prerendered page.
        try await serve({ $0.live = nil }) { server, _ in #expect(await open(server).status == 404) }
        var site = makeTestSite()
        site.live = LiveUpdates()
        #expect(await SiteServer(site: site).respond(method: "GET", path: "/_skerry/live/").status == 404)
    }

    @Test func contentCannotForgeAnEvent() async throws {
        try await serve { server, state in
            state.text.withLock { $0 = "a\r\rid: x\revent: evil\r\ndata: b\n\nevent: evil\ndata: c" }
            let stream = try StreamReader(await open(server))
            let events = try #require(await stream.next())
            #expect(events.count == 2 && !events.contains { $0.name == "evil" || $0.id == "x" })
        }
    }

    @Test func aSiteUnderAPathListensThere() async throws {
        var site = makeTestSite(pages: [LivePageContent.self], url: "https://test.example/repo/")
        site.stage = .production
        site.live = LiveUpdates()
        let server = SiteServer(site: site)
        #expect(String(decoding: await server.respond(method: "GET", path: "/repo/live/").body, as: UTF8.self).contains("data-sk-live=\"/repo/_skerry/live/live/\""))
        #expect(await open(server, "/repo/_skerry/live/live/").status == 200)
    }

    struct Wrong: PrerenderedPage {
        var meta: PageMeta<TestRoute> { PageMeta(title: "Wrong", description: "d") }
        var content: some HTML {
            Heading("Wrong")
            Live(TestTag.all) { Live(TestTag.item("a")) { RawHTML(unsafe: "<form></form>") } }
        }
        static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
        static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Wrong { Wrong() }
    }

    @Test func misuseFailsTheBuild() async throws {
        guard case .page(let page) = try await SiteRenderer(site: makeTestSite(pages: [Wrong.self])).render(.home) else { return }
        for part in ["Live inside a Live", "it is prerendered", "has a form inside Live"] {
            #expect(page.contentModelProblems.contains { $0.contains(part) }, "\(page.contentModelProblems)")
        }
        try await serve({ $0.live = nil }) { server, _ in
            guard case .page(let page) = try await server.renderer.render(.live) else { return }
            #expect(page.contentModelProblems.contains { $0.contains("set site.live = LiveUpdates()") })
            #expect(!page.html.contains("EventSource"))
        }
    }
}
