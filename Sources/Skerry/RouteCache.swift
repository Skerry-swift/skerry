import Foundation
import Synchronization

/// What a cached page depends on, as cases of a site's own enum, so a misspelled tag does not
/// compile:
///
///     enum Tag: CacheTag { case product(String), catalog }
///
///     context.cache.set(maxAge: .minutes(5), tags: [Tag.product(id), Tag.catalog])
///     try await context.cache.invalidate(Tag.product(id))
public protocol CacheTag: Sendable {
    /// Unique on the site. The default is the type and case with its values.
    var cacheKey: String { get }
}

public extension CacheTag {
    var cacheKey: String { String(reflecting: Self.self) + "." + String(describing: self) }
}

/// How long the server may reuse an on-demand page, and what makes it out of date.
public struct CacheRule: Sendable {
    public let maxAge: CacheAge
    /// After `maxAge`, how long the old page may still be sent while a new one renders.
    public let staleWhileRevalidate: CacheAge
    public let tags: [any CacheTag]

    public init(maxAge: CacheAge, staleWhileRevalidate: CacheAge = .seconds(0), tags: [any CacheTag] = []) {
        self.maxAge = maxAge
        self.staleWhileRevalidate = staleWhileRevalidate
        self.tags = tags
    }
}

/// A rendered page as a cache keeps it.
public struct CachedPage: Sendable {
    public let headers: [(String, String)]
    public let body: Data
    public let lastModified: Date?
    public let stored: Date
    public let maxAge: Int
    public let staleWhileRevalidate: Int
    public let tags: Set<String>

    public init(headers: [(String, String)], body: Data, lastModified: Date?, stored: Date, maxAge: Int, staleWhileRevalidate: Int, tags: Set<String>) {
        self.headers = headers
        self.body = body
        self.lastModified = lastModified
        self.stored = stored
        self.maxAge = maxAge
        self.staleWhileRevalidate = staleWhileRevalidate
        self.tags = tags
    }

    var size: Int { body.count + headers.reduce(0) { $0 + $1.0.utf8.count + $1.1.utf8.count } + tags.reduce(0) { $0 + $1.utf8.count } }
}

/// Where cached pages live. The default, ``MemoryRouteCache``, is one process's memory; a
/// site with several servers needs a shared one, or each keeps pages the others invalidated.
public protocol RouteCacheProvider: Sendable {
    func page(for key: String) async throws -> CachedPage?
    func store(_ page: CachedPage, for key: String) async throws
    /// Removes every page with any of `tags`.
    func invalidate(_ tags: Set<String>) async throws
}

/// Cached pages in this process's memory, the least recently used dropped first.
public final class MemoryRouteCache: RouteCacheProvider {
    private struct State {
        var pages: [String: (page: CachedPage, used: UInt64)] = [:]
        var keys: [String: Set<String>] = [:]
        var bytes = 0
        var clock: UInt64 = 0

        mutating func remove(_ key: String) {
            guard let (page, _) = pages.removeValue(forKey: key) else { return }
            bytes -= page.size
            for tag in page.tags {
                keys[tag]?.remove(key)
                if keys[tag]?.isEmpty == true { keys[tag] = nil }
            }
        }
    }

    let maxBytes: Int
    private let state = Mutex(State())

    public init(maxBytes: Int = 64 << 20) {
        self.maxBytes = maxBytes
    }

    public func page(for key: String) -> CachedPage? {
        state.withLock { state in
            state.clock += 1
            state.pages[key]?.used = state.clock
            return state.pages[key]?.page
        }
    }

    public func store(_ page: CachedPage, for key: String) {
        state.withLock { state in
            state.remove(key)
            guard page.size <= maxBytes else { return }
            state.clock += 1
            state.pages[key] = (page, state.clock)
            state.bytes += page.size
            for tag in page.tags { state.keys[tag, default: []].insert(key) }
            guard state.bytes > maxBytes else { return }
            // Down to nine tenths, so a full cache does not sort on every store.
            for (old, _) in state.pages.map({ ($0.key, $0.value.used) }).sorted(by: { $0.1 < $1.1 }) {
                guard state.bytes > maxBytes / 10 * 9, old != key else { break }
                state.remove(old)
            }
        }
    }

    public func invalidate(_ tags: Set<String>) {
        state.withLock { state in
            for key in tags.flatMap({ state.keys[$0] ?? [] }) { state.remove(key) }
        }
    }

    var count: Int { state.withLock { $0.pages.count } }
}

/// A server's cache of on-demand pages. Reach it as `context.cache` in a page's `load` and in
/// an action, or as ``SiteServer/cache``.
public final class RouteCache: Sendable {
    let provider: any RouteCacheProvider
    private let state = Mutex((invalidations: UInt64(0), refreshing: Set<String>()))
    private let observers = Mutex((last: 0, handlers: [Int: @Sendable (Set<String>) -> Void]()))

    init(provider: any RouteCacheProvider) {
        self.provider = provider
    }

    /// Drops every page with any of these tags, and keeps a page that was rendering meanwhile
    /// from being stored, since it may have read the old data. Call it after the change is
    /// saved.
    public func invalidate(_ tags: any CacheTag...) async throws {
        try await invalidate(tags)
    }

    public func invalidate(_ tags: [any CacheTag]) async throws {
        let keys = Set(tags.map(\.cacheKey))
        state.withLock { $0.invalidations += 1 }
        // Even if the provider fails: the data changed all the same.
        defer { for handler in observers.withLock({ $0.handlers.values.map { $0 } }) { handler(keys) } }
        try await provider.invalidate(keys)
        // Again, for a page that was stored between the two.
        state.withLock { $0.invalidations += 1 }
    }

    /// Calls `handler` with the tags of every invalidation in this process, once their pages
    /// are dropped, for as long as the result is kept.
    package func observe(_ handler: @escaping @Sendable (Set<String>) -> Void) -> Observation {
        Observation(cache: self, id: observers.withLock {
            $0.last += 1
            $0.handlers[$0.last] = handler
            return $0.last
        })
    }

    package final class Observation: Sendable {
        private let cache: RouteCache
        private let id: Int

        init(cache: RouteCache, id: Int) {
            self.cache = cache
            self.id = id
        }

        deinit {
            // Let go of outside the lock, since it may hold the last reference to another.
            _ = cache.observers.withLock { $0.handlers.removeValue(forKey: id) }
        }
    }

    package var invalidations: UInt64 { state.withLock { $0.invalidations } }

    /// Stores a page unless something was invalidated since `invalidations` was read.
    func store(_ page: CachedPage, for key: String, ifStill invalidations: UInt64) async throws {
        guard self.invalidations == invalidations else { return }
        try await provider.store(page, for: key)
        // An invalidation that ran during the store may have missed this page.
        if self.invalidations != invalidations { try await provider.invalidate(page.tags) }
    }

    /// True for the one caller that should refresh `key`; it calls ``endRefresh(_:)`` after.
    func beginRefresh(_ key: String) -> Bool { state.withLock { $0.refreshing.insert(key).inserted } }
    func endRefresh(_ key: String) { state.withLock { _ = $0.refreshing.remove(key) } }
}

/// `context.cache` in an on-demand page's `load`: whether the server may reuse this page, and
/// for how long. Pages are not cached unless they or `site.cacheRules` say so.
///
/// A cached page goes to every visitor, so a page that reads the request (a header, a cookie,
/// the session, the address) or holds a form is never stored, whatever it sets; the server
/// logs why. Two addresses for one route share a copy, so a page that reads the raw query
/// is not stored either: use the route's parameters.
public final class PageCache: Sendable {
    let routes: RouteCache?
    private let current = Mutex<CacheRule?>(nil)

    init(routes: RouteCache?) {
        self.routes = routes
    }

    public func set(maxAge: CacheAge, staleWhileRevalidate: CacheAge = .seconds(0), tags: [any CacheTag] = []) {
        current.withLock { $0 = CacheRule(maxAge: maxAge, staleWhileRevalidate: staleWhileRevalidate, tags: tags) }
    }

    /// See ``RouteCache/invalidate(_:)``. Does nothing in the static build, which has no cache.
    public func invalidate(_ tags: any CacheTag...) async throws {
        try await routes?.invalidate(tags)
    }

    var rule: CacheRule? { current.withLock { $0 } }
}

/// What a page read from its request, which decides whether other visitors may get it.
final class RequestReads: Sendable {
    private let names = Mutex<Set<String>>([])
    func note(_ name: String) { names.withLock { _ = $0.insert(name) } }
    var all: [String] { names.withLock { $0.sorted() } }
}
