import Foundation
import Skerry
import Synchronization

/// Live updates for a site, plugged into the core as a ``SiteExtension``. Sites without a
/// ``Live`` never import this module, so they don't compile it.
///
///     var site = Site(...)
///     site.live = LiveUpdates()
///
/// A page listens at its own path under `/_skerry/live/`. The stream is server-sent events, so a
/// proxy in front of the server must pass a response on as it arrives.
public struct LiveUpdates: SiteExtension {
    static let path = "/_skerry/live"

    /// How many pages may listen at once. One more is refused with 503: it still works, without
    /// updates, and asks again half a minute later.
    public var maxConnections: Int
    /// How often a quiet stream sends a comment, which keeps proxies from closing it and shows
    /// the server which browsers are gone.
    var heartbeat: Duration = .seconds(20)
    /// Shared by every copy of the site.
    let hub = LiveHub()

    public init(maxConnections: Int = 1_000) {
        self.maxConnections = maxConnections
    }

    public func respond(to path: String, request: RequestInfo, context: ExtensionServeContext) async -> ServedResponse? {
        guard path.hasPrefix(Self.path + "/") else { return nil }
        // Another site could not read the stream, but it could hold connections open.
        if let from = request.header("sec-fetch-site"), !["same-origin", "none"].contains(from) { return Self.plain(403, "Forbidden") }
        guard let route = context.onDemandRoute(String(path.dropFirst(Self.path.count)), request) else { return Self.plain(404, "Not Found") }
        guard let place = hub.enter(limit: maxConnections) else { return Self.plain(503, "Service Unavailable") }
        let connection = LiveConnection(route: route, hub: hub, place: place, cache: context.cache, heartbeat: heartbeat, log: context.log)
        do {
            guard try await connection.start() else { return Self.plain(404, "Not Found") }
        } catch let error as PageError {
            return switch error {
            case .unauthorized: Self.plain(401, "Unauthorized")
            case .forbidden: Self.plain(403, "Forbidden")
            case .notFound, .redirect: Self.plain(404, "Not Found")
            }
        } catch {
            context.log("live updates for \(route.path) failed: \(error)")
            return Self.plain(500, "Internal Server Error")
        }
        var response = ServedResponse(status: 200, headers: [
            ("Content-Type", "text/event-stream; charset=utf-8"), ("Cache-Control", "no-store"), ("X-Content-Type-Options", "nosniff"),
            // nginx holds a response back until it is complete, unless told not to.
            ("X-Accel-Buffering", "no"),
        ], body: Data())
        response.events = AsyncStream { await connection.next() }
        return response
    }

    private static func plain(_ status: Int, _ text: String) -> ServedResponse {
        ServedResponse(status: status, headers: [("Content-Type", "text/plain; charset=utf-8"), ("Cache-Control", "no-store")], body: Data(text.utf8))
    }
}

extension Site {
    /// Live updates, for the pages that have a ``Live``; nil, the default, for none.
    public var live: LiveUpdates? {
        get { siteExtension(LiveUpdates.self) }
        set {
            if let newValue { setSiteExtension(newValue) } else { removeSiteExtension(LiveUpdates.self) }
        }
    }
}

/// The live parts of a page, as rendered at one moment.
struct LivePage: Sendable {
    let regions: [LiveRegion]
    /// The stylesheet of the layout primitives in it, whose rules new content may need.
    let stylesheet: String
    /// Nothing in it depends on who asked.
    let isForEveryone: Bool
}

/// Counts connections, and renders a page once for all who show it.
final class LiveHub: Sendable {
    private struct Shared {
        let invalidations: UInt64
        let started: ContinuousClock.Instant
        let page: Task<LivePage, any Error>
    }
    private let connections = Mutex(0)
    private let shared = Mutex<[String: Shared]>([:])

    /// Gives its place back when the connection is gone.
    final class Place: Sendable {
        let hub: LiveHub
        init(hub: LiveHub) { self.hub = hub }
        deinit { hub.connections.withLock { $0 -= 1 } }
    }

    var count: Int { connections.withLock { $0 } }

    func enter(limit: Int) -> Place? {
        let isIn = connections.withLock { count in
            guard count < limit else { return false }
            count += 1
            return true
        }
        return isIn ? Place(hub: self) : nil
    }

    /// The page now. Visitors asking within a second of each other share one rendering, if it
    /// turns out to be the same for everyone and nothing was invalidated since it started.
    func page(_ route: ServedRoute, cache: RouteCache) async throws -> LivePage {
        // Each visitor's own rules, before anything shared.
        let visitor = try await route.visitor()
        let now = ContinuousClock.now, invalidations = cache.invalidations
        let (task, isMine) = shared.withLock { shared in
            if let known = shared[route.path], known.invalidations == invalidations, now - known.started < .seconds(1) { return (known.page, false) }
            if shared.count >= 256 { shared = shared.filter { now - $0.value.started < .seconds(1) } }
            // Not part of this connection's task: others may wait for it after this one is gone.
            let task = Task { try await Self.render(route, visitor) }
            shared[route.path] = Shared(invalidations: invalidations, started: now, page: task)
            return (task, true)
        }
        if isMine { return try await task.value }
        if let page = try? await task.value, page.isForEveryone { return page }
        return try await Self.render(route, visitor)
    }

    private static func render(_ route: ServedRoute, _ visitor: Visitor) async throws -> LivePage {
        let (page, isForEveryone) = try await route.render(visitor)
        return LivePage(
            regions: page.records.compactMap { $0 as? LiveRegion },
            stylesheet: page.layoutStylesheet.map { route.basePath + $0.href } ?? "", isForEveryone: isForEveryone
        )
    }
}

/// One browser's stream. It is asked for the next piece only once the last one is sent, so a
/// slow browser skips what is out of date by then instead of queueing it.
actor LiveConnection {
    private let route: ServedRoute
    private let hub: LiveHub
    private let place: LiveHub.Place
    private let cache: RouteCache
    private let heartbeat: Duration
    private let log: @Sendable (String) -> Void
    private let changes = Changes()
    private let observation: RouteCache.Observation
    private var first: Data?
    private var sent: [String: String] = [:]
    private var tags: Set<String> = []
    private var rendered = ContinuousClock.now

    /// The least time between two updates, for data that changes all the time.
    static let pause = Duration.milliseconds(100)

    init(route: ServedRoute, hub: LiveHub, place: LiveHub.Place, cache: RouteCache, heartbeat: Duration, log: @escaping @Sendable (String) -> Void) {
        self.route = route
        self.hub = hub
        self.place = place
        self.cache = cache
        self.heartbeat = heartbeat
        self.log = log
        // Before the first rendering, so no change falls between the two.
        observation = cache.observe { [changes] in changes.add($0) }
    }

    /// Renders the page as it is now: whatever changed since the browser got its copy goes out
    /// first. False when the page has nothing live.
    func start() async throws -> Bool {
        let update = try await update()
        // After a restart, browsers come back spread over a few seconds.
        first = Data("retry: \(Int.random(in: 1_000...5_000))\n\n".utf8) + (update ?? Data())
        return !sent.isEmpty
    }

    /// What to send next; nil ends the stream.
    func next() async -> Data? {
        if let first {
            self.first = nil
            return first
        }
        let deadline = ContinuousClock.now + heartbeat
        while !Task.isCancelled {
            guard await changes.wait(until: deadline) else { return Task.isCancelled ? nil : Data(":\n\n".utf8) }
            guard !changes.take().isDisjoint(with: tags) else { continue }
            let rest = rendered + Self.pause - .now
            if rest > .zero { try? await Task.sleep(for: rest) }
            // Whatever came in meanwhile is in the rendering that starts now.
            _ = changes.take()
            do {
                if let update = try await update() { return update }
            } catch {
                // The browser asks again, and the answer to that says what is wrong.
                if !(error is PageError) { log("live updates for \(route.path) failed: \(error)") }
                return nil
            }
        }
        return nil
    }

    /// Events for the parts that differ from what was sent last.
    private func update() async throws -> Data? {
        rendered = .now
        let page = try await hub.page(route, cache: cache)
        tags = page.regions.reduce(into: []) { $0.formUnion($1.tags) }
        var events = ""
        for region in page.regions where sent[region.id] != region.version {
            sent[region.id] = region.version
            events += "event: \(region.id)\nid: \(region.version)\ndata: \(page.stylesheet)\n"
            // Any of these ends a line in an event stream.
            let lines = region.html.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            for line in lines.split(separator: "\n", omittingEmptySubsequences: false) { events += "data: \(line)\n" }
            events += "\n"
        }
        return events.isEmpty ? nil : Data(events.utf8)
    }
}

/// Invalidated tags waiting for a connection to look at them.
final class Changes: Sendable {
    private struct State {
        var tags: Set<String> = []
        var waiter: CheckedContinuation<Void, Never>?
    }
    private let state = Mutex(State())

    func add(_ tags: Set<String>) {
        let waiter = state.withLock { state in
            state.tags.formUnion(tags)
            defer { state.waiter = nil }
            return state.waiter
        }
        waiter?.resume()
    }

    func take() -> Set<String> {
        state.withLock { state in
            defer { state.tags = [] }
            return state.tags
        }
    }

    /// True as soon as there is a tag, false at the deadline or when cancelled.
    func wait(until deadline: ContinuousClock.Instant) async -> Bool {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.signal() }
            group.addTask { try? await Task.sleep(until: deadline) }
            await group.next()
            group.cancelAll()
        }
        return state.withLock { !$0.tags.isEmpty }
    }

    private func signal() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let isDone = state.withLock { state in
                    // Cancelled before it got here: the handler has run already.
                    if !state.tags.isEmpty || Task.isCancelled { return true }
                    state.waiter = continuation
                    return false
                }
                if isDone { continuation.resume() }
            }
        } onCancel: {
            state.withLock { state in
                defer { state.waiter = nil }
                return state.waiter
            }?.resume()
        }
    }
}
