import Foundation
import SkerryShared

/// A response from ``SiteServer``, independent of the HTTP library serving it.
public struct ServedResponse: Sendable {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data
    /// Set for a response that goes on, such as an event stream: the server sends each piece as
    /// it comes, instead of `body`, until the stream ends or the client is gone.
    public var events: AsyncStream<Data>?

    public init(status: Int, headers: [(String, String)], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.0.lowercased() == name.lowercased() }?.1
    }
}

/// Answers requests for a site: hashed assets, fixed files, generated plumbing files, prerendered and
/// on-demand pages, the not-found page and the report endpoint. The Hummingbird adapter (SkerryServer)
/// in `serve(_:host:port:)` is a thin shell around this, so tests need no sockets.
public struct SiteServer<Route: Routable>: Sendable {
    public let site: Site<Route>
    let renderer: SiteRenderer<Route>
    let assets: [String: PublicAsset]
    /// The cache of on-demand pages, to invalidate from outside a request, such as a job.
    public let cache: RouteCache
    /// Set in production: prerendered routes, assets, robots, sitemap and 404 come from
    /// the built directory, and only on-demand routes are rendered.
    let prebuilt: (directory: URL, index: DistIndex)?
    /// Set when `skerry dev` runs this server: pages get its reload script.
    var reload: DevReload?

    /// Development: every route is rendered per request, so edits show without a build.
    public init(site: Site<Route>) {
        self.site = site
        self.renderer = SiteRenderer(site: site)
        self.cache = RouteCache(provider: site.cacheProvider)
        self.assets = Dictionary(uniqueKeysWithValues: site.allAssets.map { ($0.href, $0) })
        self.prebuilt = nil
        if site.stage == .development, let port = ProcessInfo.processInfo.environment[DevReload.portVariable].flatMap({ Int($0) }) {
            self.reload = DevReload(port: port)
        }
    }

    /// Production: serves the output of `StaticBuilder` from `directory` and renders only
    /// on-demand routes. Throws when the directory holds no skerry build.
    public init(site: Site<Route>, prebuilt directory: URL) throws {
        self.site = site
        self.renderer = SiteRenderer(site: site)
        self.cache = RouteCache(provider: site.cacheProvider)
        self.assets = Dictionary(uniqueKeysWithValues: site.allAssets.map { ($0.href, $0) })
        let problems = site.extensions.flatMap { $0.problems(stage: site.stage, serving: true) }
        if !problems.isEmpty { throw SiteBuildError(problems) }
        self.prebuilt = (directory, try DistIndex.load(from: directory))
    }

    /// True when serving a prebuilt directory.
    public var servesPrebuilt: Bool { prebuilt != nil }

    private func prebuiltFile(_ relative: String) -> Data? {
        guard let prebuilt else { return nil }
        return try? Data(contentsOf: prebuilt.directory.appending(path: relative))
    }

    /// The largest request body an HTTP server should pass to ``respond(method:path:query:headers:body:)``;
    /// larger ones get 413 from the server.
    public static var maxBodySize: Int { 1 << 20 }

    /// What takes this request's body as it arrives, such as a form with a file. An HTTP server
    /// asks before it reads the body, hands over every chunk until told to stop, and then calls
    /// ``respond(method:path:query:headers:body:clientAddress:receiver:)`` with the receiver and
    /// no body. Nil means to read the body into memory, up to ``maxBodySize``.
    public func receiver(method: String, path: String, query: String? = nil, headers: [String: String] = [:], clientAddress: String? = nil) async -> (any BodyReceiver)? {
        guard method == "POST", let sitePath = sitePath(path) else { return nil }
        let request = RequestInfo(method: method, headers: headers, query: query, clientAddress: clientAddress)
        guard let context = postContext(request, path: sitePath) else { return nil }
        for siteExtension in site.extensions {
            if let receiver = await siteExtension.receiver(for: request, context: context) { return receiver }
        }
        return nil
    }

    /// Answers a request. `path` is the URL path as requested, under the site's
    /// ``Site/basePath``; paths outside it are not found.
    public func respond(method: String, path: String, query: String? = nil, headers: [String: String] = [:], body: Data = Data(), clientAddress: String? = nil, receiver: (any BodyReceiver)? = nil) async -> ServedResponse {
        var response: ServedResponse
        let headers = reload == nil ? headers : headers.filter { !DevReload.isConditional($0.key) }
        var request = RequestInfo(method: method, headers: headers, body: body, query: query, clientAddress: clientAddress)
        request.receiver = receiver
        if let sitePath = sitePath(path) {
            response = await route(request, path: sitePath)
        } else if !site.basePath.isEmpty, path == site.basePath {
            // The site's root page is `/repo/`.
            response = ServedResponse(status: 308, headers: [("Location", site.href("/") + (query.map { $0.isEmpty ? "" : "?" + $0 } ?? ""))], body: Data())
        } else {
            response = finish(await notFound(), head: method == "HEAD")
        }
        // Outside production every response says noindex, and robots.txt allows crawling so
        // crawlers can see it.
        if site.stage != .production, response.header("X-Robots-Tag") == nil {
            response.headers.append(("X-Robots-Tag", "noindex"))
        }
        if let reload {
            var bytes = [UInt8](response.body)
            reload.apply(headers: &response.headers, body: &bytes)
            response.body = Data(bytes)
        }
        return response
    }

    /// The path relative to the site's root, for a request path under ``Site/basePath``.
    private func sitePath(_ path: String) -> String? {
        guard path.hasPrefix(site.basePath) else { return nil }
        let rest = path.dropFirst(site.basePath.count)
        return rest.hasPrefix("/") ? String(rest) : nil
    }

    /// A `Location` header value: a path relative to the site's root gets its base path.
    private func locationHeader(_ target: String) -> String {
        target.hasPrefix("/") ? site.href(target) : target
    }

    /// Page-type security (cross-origin isolation) for a route's response.
    private func withPageSecurity(_ headers: [(String, String)], for route: Route) -> [(String, String)] {
        let security = site.page(route).security
        guard security.isIsolated else { return headers }
        var result = headers.map { $0.0 == "Cross-Origin-Opener-Policy" ? ($0.0, "same-origin") : $0 }
        result += site.security.isolationHeaders(security, target: .server)
        return result
    }

    /// A post to an on-demand route, for the extension that handles actions.
    private func postContext(_ request: RequestInfo, path: String) -> ExtensionPostContext? {
        guard !site.extensions.isEmpty, let location = RouteLocation(path: path, query: request.query),
              let route = Route(location: location), site.rendering(of: route) == .onDemand else { return nil }
        return ExtensionPostContext(
            route: route, stage: site.stage, baseURL: site.baseURL, basePath: site.basePath,
            visitor: { try await site.visitor(for: $0, route: route) }, signIn: signIn(for: route),
            render: { request in
                do {
                    let visitor = try await site.visitor(for: request, route: route)
                    guard case .page(let page) = try await renderer.render(route, request: request, cache: PageCache(routes: nil), visitor: visitor), SecretRegistry.leaks(in: page.html) == 0 else { return nil }
                    return page
                } catch is PageError {
                    return nil
                } catch {
                    log("\(path) failed: \(error)")
                    return nil
                }
            },
            errorResponse: { await errorResponse() }, cache: cache, log: { log($0) }, extensions: site.extensions
        )
    }

    private func postResponse(_ request: RequestInfo, path: String) async -> ServedResponse? {
        guard let context = postContext(request, path: path) else { return nil }
        for siteExtension in site.extensions {
            guard var response = await siteExtension.respond(toPost: request, context: context) else { continue }
            response.headers = response.headers.map { $0.0 == "Location" ? ($0.0, locationHeader($0.1)) : $0 }
            return finish(response, head: false)
        }
        return nil
    }

    /// The part of a file a `Range` header asks for.
    private func ranged(_ response: ServedResponse, request: RequestInfo) -> ServedResponse {
        guard let range = ByteRange.resolve(request.header("range"), count: response.body.count) else { return response }
        var part = response
        let count = response.body.count
        if range.isEmpty {
            return ServedResponse(status: 416, headers: [("Content-Range", "bytes */\(count)")], body: Data())
        }
        part.status = 206
        part.headers += [("Accept-Ranges", "bytes"), ("Content-Range", "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(count)")]
        part.body = Data(response.body.dropFirst(range.lowerBound).prefix(range.count))
        return part
    }

    private func route(_ request: RequestInfo, path: String) async -> ServedResponse {
        let (method, query) = (request.method, request.query)
        let isHead = method == "HEAD"

        if path == SecurityPolicy.reportPath {
            guard method == "POST" else { return plain(405, "Method Not Allowed") }
            return ServedResponse(status: 204, headers: [("Cache-Control", "no-store")], body: Data())
        }
        let context = ExtensionServeContext(
            prebuiltDirectory: prebuilt?.directory, assetHeaders: site.security.assetHeaders(stage: site.stage), stage: site.stage,
            siteName: site.name, baseURL: site.baseURL, visitor: { try await site.visitor(for: $0, route: nil, values: $1) }, cache: cache, log: { log($0) }, onDemandRoute: { onDemandRoute($0, $1) }, extensions: site.extensions
        )
        if method == "POST" {
            for siteExtension in site.extensions {
                if let response = await siteExtension.respond(toPost: request, at: path, context: context) { return response }
            }
            if let response = await postResponse(request, path: path) { return response }
        }
        guard method == "GET" || isHead else { return plain(405, "Method Not Allowed") }

        for siteExtension in site.extensions {
            if let response = await siteExtension.respond(to: path, request: request, context: context) {
                return finish(response, head: isHead)
            }
        }
        if let asset = assets[path], let data = prebuiltFile(String(path.dropFirst())) ?? (try? asset.data()) {
            let etag = "\"" + asset.contentHash + "\""
            let headers = [("Content-Type", asset.contentType), ("ETag", etag)] + site.security.assetHeaders(stage: site.stage)
            if request.header("if-none-match") == etag {
                return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
            }
            return finish(ranged(ServedResponse(status: 200, headers: headers, body: data), request: request), head: isHead)
        }
        if path.hasPrefix("/media/"), !path.contains(".."),
           let data = prebuiltFile(String(path.dropFirst())) ?? PermanentFile.rendered.withLock({ $0[path] }).flatMap({ try? $0.data() }) {
            let etag = "\"" + String(SHA256.hex([UInt8](data)).prefix(16)) + "\""
            let type = PublicAsset(source: path, contents: Data()).contentType
            let headers = [("Content-Type", type), ("Cache-Control", FixedFile.cacheControl), ("ETag", etag)] + site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath)
            if Self.notModified(request: request, etag: etag, lastModified: nil) {
                return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
            }
            return finish(ranged(ServedResponse(status: 200, headers: headers, body: data), request: request), head: isHead)
        }
        if let rules = site.speculationFile, path == rules.href {
            let headers = [("Content-Type", SpeculationFile.contentType)] + site.security.assetHeaders(stage: site.stage)
            return finish(ServedResponse(status: 200, headers: headers, body: Data(rules.json.utf8)), head: isHead)
        }
        if let sheet = GeneratedStylesheet.registered(path) {
            let etag = "\"" + sheet.contentHash + "\""
            let headers = [("Content-Type", "text/css; charset=utf-8"), ("ETag", etag)] + site.security.assetHeaders(stage: site.stage)
            if request.header("if-none-match") == etag {
                return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
            }
            return finish(ServedResponse(status: 200, headers: headers, body: Data(sheet.css.utf8)), head: isHead)
        }
        if let file = site.fixedFiles.first(where: { $0.path == path }), let data = prebuiltFile(file.relativePath) ?? (try? file.asset.data()) {
            let etag = "\"" + file.asset.contentHash + "\""
            let headers = [("Content-Type", file.contentType), ("Cache-Control", FixedFile.cacheControl), ("ETag", etag)] + site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath)
            if Self.notModified(request: request, etag: etag, lastModified: nil) {
                return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
            }
            return finish(ServedResponse(status: 200, headers: headers, body: data), head: isHead)
        }
        if prebuilt != nil, path == "/robots.txt" || path == "/sitemap.xml" || path.hasPrefix("/sitemap-"),
           let data = prebuiltFile(String(path.dropFirst())) {
            let type = path.hasSuffix(".xml") ? "application/xml; charset=utf-8" : "text/plain; charset=utf-8"
            return finish(ServedResponse(status: 200, headers: [("Content-Type", type), ("Cache-Control", "public, max-age=0, must-revalidate")], body: data), head: isHead)
        }
        if path == "/robots.txt" {
            let text = site.robots.render(sitemapURL: site.baseURL + "/sitemap.xml", basePath: site.basePath, stage: site.stage)
            return finish(textResponse(text, type: "text/plain; charset=utf-8"), head: isHead)
        }
        if path == "/sitemap.xml" {
            return finish(await sitemapResponse(), head: isHead)
        }
        if let file = site.generatedFiles.first(where: { $0.path == path }), let type = file.contentType {
            return finish(await generatedResponse(file, type: type), head: isHead)
        }

        guard let location = RouteLocation(path: path, query: query) else {
            return finish(await notFound(), head: isHead)
        }
        guard let route = Route(location: location) else {
            // Renamed and removed routes: one permanent hop to where the content lives now.
            if let (_, target) = Route.historicalRedirect(for: location.segments) {
                return ServedResponse(status: 308, headers: [("Location", locationHeader(target.path)), ("Cache-Control", "public, max-age=3600")], body: Data())
            }
            // Hand-written redirects; a temporary one is not cached.
            if let (redirect, target) = site.siteRedirect(for: location.segments) {
                return ServedResponse(status: redirect.permanent ? 308 : 307, headers: [("Location", locationHeader(target)), ("Cache-Control", redirect.permanent ? "public, max-age=3600" : "no-cache")], body: Data())
            }
            return finish(await notFound(), head: isHead)
        }
        // Canonical form: one URL per route, with the trailing slash.
        if route.path != path + (query.map { $0.isEmpty ? "" : "?" + $0 } ?? "") && route.location.segments == location.segments && !path.hasSuffix("/") {
            return ServedResponse(status: 308, headers: [("Location", locationHeader(route.path))], body: Data())
        }
        let isOnDemand = site.rendering(of: route) == .onDemand
        if !isOnDemand, let problem = site.requirementProblem(for: route) {
            log(problem)
            return finish(await errorResponse(), head: isHead)
        }
        if let prebuilt, !isOnDemand {
            return finish(servePrebuilt(route, from: prebuilt, request: request), head: isHead)
        }
        // Before the cache, which holds pages for everyone the rules let through.
        var visitor: Visitor?
        if isOnDemand {
            do {
                visitor = try await site.visitor(for: request, route: route)
            } catch {
                return finish(await failed(route, error), head: isHead)
            }
        }
        if let cached = await cachedResponse(for: route, request: request) { return finish(cached, head: isHead) }
        return finish(await rendered(route, request: request, visitor: visitor), head: isHead)
    }

    private func onDemandRoute(_ path: String, _ request: RequestInfo) -> ServedRoute? {
        guard let location = RouteLocation(path: path, query: request.query), let route = Route(location: location),
              site.rendering(of: route) == .onDemand else { return nil }
        return ServedRoute(path: route.path, basePath: site.basePath, visitor: { try await site.visitor(for: request, route: route) }) { visitor in
            let reads = RequestReads()
            let request = request.noting(reads)
            let visitor = Visitor(request: request, values: visitor.values.noting(reads), stage: site.stage, extensions: site.extensions)
            guard case .page(let page) = try await renderer.render(route, request: request, cache: PageCache(routes: cache), visitor: visitor) else { throw PageError.notFound }
            if SecretRegistry.leaks(in: page.html) > 0 {
                log("\(route.path) contains the value of a Secret from Env; refusing to send it")
                throw PageError.notFound
            }
            return (page, !page.isPersonal && reads.all.isEmpty)
        }
    }

    /// Where a visitor signs in for `route`; nil when that is the page itself.
    private func signIn(for route: Route) -> Route? {
        guard let target = site.signIn?(route), target.location.segments != route.location.segments else { return nil }
        return target
    }

    /// The answer when middleware or a page's `load` throws.
    private func failed(_ route: Route, _ error: any Error) async -> ServedResponse {
        switch error {
        case PageError.notFound:
            return await notFound()
        case PageError.redirect(let target, let permanent):
            // It depends on who asked, so nothing may keep it.
            return ServedResponse(status: permanent ? 308 : 307, headers: [("Location", locationHeader(target.path)), ("Cache-Control", "no-store")], body: Data())
        case PageError.unauthorized:
            guard let target = signIn(for: route) else { return plain(401, "Unauthorized") }
            return ServedResponse(status: 307, headers: [("Location", locationHeader(target.path)), ("Cache-Control", "no-store")], body: Data())
        case PageError.forbidden:
            return plain(403, "Forbidden")
        default:
            // Details are logged, never shown.
            log("\(route.path) failed: \(error)")
            return await errorResponse()
        }
    }

    /// A stored copy of the page. One past its `maxAge` is still sent within its
    /// stale-while-revalidate time, while one request renders its replacement.
    private func cachedResponse(for route: Route, request: RequestInfo) async -> ServedResponse? {
        guard site.stage != .development else { return nil }
        let key = route.path
        let page: CachedPage
        do {
            guard let found = try await cache.provider.page(for: key) else { return nil }
            page = found
        } catch {
            // Without its cache the site is slower, not down.
            log("the route cache failed: \(error)")
            return nil
        }
        let age = Int(Date().timeIntervalSince(page.stored))
        guard age < page.maxAge + page.staleWhileRevalidate else { return nil }
        if age >= page.maxAge, cache.beginRefresh(key) {
            let plain = RequestInfo(method: "GET", headers: [:])
            Task {
                _ = await rendered(route, request: plain)
                cache.endRefresh(key)
            }
        }
        return conditional(page.headers + [("Cache-Status", "skerry; hit; ttl=\(page.maxAge - age)")], page.body, lastModified: page.lastModified, request: request)
    }

    private func conditional(_ headers: [(String, String)], _ body: Data, lastModified: Date?, request: RequestInfo) -> ServedResponse {
        let etag = headers.first { $0.0 == "ETag" }?.1 ?? ""
        if Self.notModified(request: request, etag: etag, lastModified: lastModified) {
            return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
        }
        return ServedResponse(status: 200, headers: headers, body: body)
    }

    private func rendered(_ route: Route, request: RequestInfo, visitor: Visitor? = nil) async -> ServedResponse {
        let path = route.path
        let invalidations = cache.invalidations
        let reads = RequestReads()
        let pageCache = PageCache(routes: cache)
        let request = request.noting(reads)
        let visitor = Visitor(request: request, values: (visitor?.values ?? ContextValues()).noting(reads), stage: site.stage, extensions: site.extensions)
        do {
            switch try await renderer.render(route, request: request, cache: pageCache, visitor: visitor) {
            case .redirect(let target, let permanent):
                return ServedResponse(status: permanent ? 308 : 307, headers: [("Location", locationHeader(target))], body: Data())
            case .page(let page):
                if SecretRegistry.leaks(in: page.html) > 0 {
                    log("\(path) contains the value of a Secret from Env; refusing to send it")
                    return await errorResponse()
                }
                if !page.contentModelProblems.isEmpty {
                    log("\(path): " + page.contentModelProblems.joined(separator: "; "))
                }
                let body = Data(page.html.utf8)
                let etag = DistIndex.etag(for: body)
                var cacheControl = page.cacheControl
                if cacheControl.hasPrefix("public"), !site.requirements(route).isEmpty {
                    log("\(path) asks shared caches to keep it, but not everyone may open it; it was sent as private")
                    cacheControl = "private, no-cache"
                }
                var headers = [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", cacheControl), ("ETag", etag)]
                if let modified = page.lastModified { headers.append(("Last-Modified", HTTPDate.string(modified))) }
                headers += site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath, scripts: page.scripts)
                headers = withPageSecurity(headers, for: route) + site.speculationHeaders + page.responseHeaders
                if let rule = pageCache.rule ?? site.cacheRules(route), rule.maxAge.seconds > 0 {
                    let refusal = page.isPersonal ? "it sets a cookie or holds a form" : reads.all.isEmpty ? nil : "it read \(reads.all.joined(separator: ", ")) of the request"
                    if let refusal {
                        log("\(path) asked to be cached, but \(refusal), so other visitors must not get it; it was not stored")
                    } else if site.stage == .development {
                        log("\(path) would be cached for \(rule.maxAge.seconds) s\(rule.tags.isEmpty ? "" : ", until " + rule.tags.map { "\($0)" }.joined(separator: " or ") + " is invalidated")")
                    } else {
                        let stored = CachedPage(
                            headers: headers, body: body, lastModified: page.lastModified, stored: Date(), maxAge: rule.maxAge.seconds,
                            staleWhileRevalidate: rule.staleWhileRevalidate.seconds, tags: Set(rule.tags.map(\.cacheKey))
                        )
                        do { try await cache.store(stored, for: path, ifStill: invalidations) } catch { log("the route cache failed: \(error)") }
                    }
                }
                if page.isPersonal {
                    // Never stored, so no validator to answer a 304 with.
                    headers.removeAll { $0.0 == "ETag" || $0.0 == "Last-Modified" }
                    return ServedResponse(status: 200, headers: headers, body: body)
                }
                return conditional(headers, body, lastModified: page.lastModified, request: request)
            }
        } catch {
            return await failed(route, error)
        }
    }

    /// RFC 9110: `If-None-Match` wins when present; otherwise `If-Modified-Since` is
    /// compared at one-second precision against the content date.
    static func notModified(request: RequestInfo, etag: String, lastModified: Date?) -> Bool {
        if let tags = request.header("if-none-match") {
            return tags == "*" || tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.contains { $0 == etag || $0 == "W/" + etag }
        }
        if let since = request.header("if-modified-since").flatMap(HTTPDate.parse), let lastModified {
            return lastModified.timeIntervalSince1970.rounded(.down) <= since.timeIntervalSince1970
        }
        return false
    }

    private func servePrebuilt(_ route: Route, from prebuilt: (directory: URL, index: DistIndex), request: RequestInfo) -> ServedResponse {
        let file = (route.location.segments + ["index.html"]).joined(separator: "/")
        guard let body = prebuiltFile(file) else {
            return prebuiltNotFound()
        }
        guard let entry = prebuilt.index.pages[route.path] else {
            // A redirect page from the build: no index entry, served as written.
            return ServedResponse(status: 200, headers: [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "public, max-age=0, must-revalidate")]
                + site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath), body: body)
        }
        var headers = [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", entry.cacheControl ?? CachePolicy.default.headerValue(for: .prerender)), ("ETag", entry.etag)]
        if let modified = entry.lastModified { headers.append(("Last-Modified", HTTPDate.string(modified))) }
        headers += site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath)
        headers = withPageSecurity(headers, for: route)
        if Self.notModified(request: request, etag: entry.etag, lastModified: entry.lastModified) {
            return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
        }
        return ServedResponse(status: 200, headers: headers, body: body)
    }

    private func prebuiltNotFound() -> ServedResponse {
        ServedResponse(
            status: 404,
            headers: [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-cache")] + site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath),
            body: prebuiltFile("404.html") ?? Data("Not Found".utf8)
        )
    }

    func log(_ message: String) {
        FileHandle.standardError.write(Data("skerry: \(message)\n".utf8))
    }

    /// The site's error page with status 500: `500.html` in production, rendered otherwise.
    /// Falls back to plain text if the error page itself fails.
    private func errorResponse() async -> ServedResponse {
        let headers = [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-store")] + site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath)
        if prebuilt != nil, let body = prebuiltFile("500.html") {
            return ServedResponse(status: 500, headers: headers, body: body)
        }
        guard let page = try? await renderer.renderStatusPage(site.error, status: 500), SecretRegistry.leaks(in: page.html) == 0 else {
            return plain(500, "Internal Server Error")
        }
        return ServedResponse(status: 500, headers: headers, body: Data(page.html.utf8))
    }

    private func notFound() async -> ServedResponse {
        if prebuilt != nil { return prebuiltNotFound() }
        guard let page = try? await renderer.renderStatusPage(site.notFound, status: 404) else { return plain(404, "Not Found") }
        return ServedResponse(
            status: 404,
            headers: [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-cache")] + site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath),
            body: Data(page.html.utf8)
        )
    }

    private func sitemapResponse() async -> ServedResponse {
        guard let planned = try? await planRoutes(for: site) else { return plain(500, "Internal Server Error") }
        var entries: [SitemapEntry] = []
        for item in planned {
            if case .page(let page)? = try? await renderer.render(item.route), !page.noindex {
                entries.append(SitemapEntry(url: site.url(for: item.route), lastModified: page.sitemapDate, images: site.extensions.flatMap { $0.sitemapImages(for: page.records, baseURL: site.baseURL) }))
            }
        }
        let file = Sitemap.files(for: entries, baseURL: site.baseURL)[0]
        return textResponse(file.contents, type: "application/xml; charset=utf-8")
    }

    /// A generated file: the built one in production, generated per request in development.
    private func generatedResponse(_ file: GeneratedFile<Route>, type: String) async -> ServedResponse {
        let data: Data
        if prebuilt != nil {
            guard let built = prebuiltFile(file.file) else { return prebuiltNotFound() }
            data = built
        } else {
            do {
                data = try await file.generate(site).data
            } catch {
                log("\(file.path) failed: \(error)")
                return await errorResponse()
            }
            if SecretRegistry.leaks(in: String(decoding: data, as: UTF8.self)) > 0 {
                log("\(file.path) contains the value of a Secret from Env; refusing to send it")
                return await errorResponse()
            }
        }
        return ServedResponse(status: 200, headers: [("Content-Type", type), ("Cache-Control", "public, max-age=0, must-revalidate")], body: data)
    }

    private func textResponse(_ text: String, type: String) -> ServedResponse {
        ServedResponse(status: 200, headers: [("Content-Type", type), ("Cache-Control", "public, max-age=0, must-revalidate")], body: Data(text.utf8))
    }

    private func plain(_ status: Int, _ text: String) -> ServedResponse {
        ServedResponse(status: status, headers: [("Content-Type", "text/plain; charset=utf-8"), ("Cache-Control", "no-store")], body: Data(text.utf8))
    }

    private func finish(_ response: ServedResponse, head: Bool) -> ServedResponse {
        var response = response
        if response.events != nil {
            // Its length is not known.
            if head { response.events = nil }
            return response
        }
        response.headers.append(("Content-Length", String(response.body.count)))
        if head { response.body = Data() }
        return response
    }
}
