import Foundation

/// A response from ``SiteServer``, independent of the HTTP library serving it.
public struct ServedResponse: Sendable {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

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
/// on-demand pages, the not-found page and the report endpoint. The Hummingbird adapter (SkerryServer, in the skerry-server package)
/// in `serve(_:host:port:)` is a thin shell around this, so tests need no sockets.
public struct SiteServer<Route: Routable>: Sendable {
    public let site: Site<Route>
    let renderer: SiteRenderer<Route>
    let assets: [String: PublicAsset]
    /// Set in production: prerendered routes, assets, robots, sitemap and 404 come from
    /// the built directory, and only on-demand routes are rendered.
    let prebuilt: (directory: URL, index: DistIndex)?

    /// Development: every route is rendered per request, so edits show without a build.
    public init(site: Site<Route>) {
        self.site = site
        self.renderer = SiteRenderer(site: site)
        self.assets = Dictionary(uniqueKeysWithValues: site.allAssets.map { ($0.href, $0) })
        self.prebuilt = nil
    }

    /// Production: serves the output of `StaticBuilder` from `directory` and renders only
    /// on-demand routes. Throws when the directory holds no skerry build.
    public init(site: Site<Route>, prebuilt directory: URL) throws {
        self.site = site
        self.renderer = SiteRenderer(site: site)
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

    /// Answers a request. `path` is the URL path as requested, under the site's
    /// ``Site/basePath``; paths outside it are not found.
    public func respond(method: String, path: String, query: String? = nil, headers: [String: String] = [:], body: Data = Data(), clientAddress: String? = nil) async -> ServedResponse {
        var response: ServedResponse
        let request = RequestInfo(method: method, headers: headers, body: body, query: query, clientAddress: clientAddress)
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

    /// A form post to an on-demand route, for the extension that handles actions.
    private func postResponse(_ request: RequestInfo, path: String) async -> ServedResponse? {
        guard !site.extensions.isEmpty, let location = RouteLocation(path: path, query: request.query),
              let route = Route(location: location), site.rendering(of: route) == .onDemand else { return nil }
        let context = ExtensionPostContext(
            route: route, stage: site.stage, baseURL: site.baseURL, basePath: site.basePath,
            render: { request in
                do {
                    guard case .page(let page) = try await renderer.render(route, request: request), SecretRegistry.leaks(in: page.html) == 0 else { return nil }
                    return page
                } catch {
                    log("\(path) failed: \(error)")
                    return nil
                }
            },
            errorResponse: { await errorResponse() }, log: { log($0) }
        )
        for siteExtension in site.extensions {
            guard var response = await siteExtension.respond(toPost: request, context: context) else { continue }
            response.headers = response.headers.map { $0.0 == "Location" ? ($0.0, locationHeader($0.1)) : $0 }
            return finish(response, head: false)
        }
        return nil
    }

    private func route(_ request: RequestInfo, path: String) async -> ServedResponse {
        let (method, query) = (request.method, request.query)
        let isHead = method == "HEAD"

        if path == SecurityPolicy.reportPath {
            guard method == "POST" else { return plain(405, "Method Not Allowed") }
            return ServedResponse(status: 204, headers: [("Cache-Control", "no-store")], body: Data())
        }
        if method == "POST", let response = await postResponse(request, path: path) { return response }
        guard method == "GET" || isHead else { return plain(405, "Method Not Allowed") }

        if !site.extensions.isEmpty {
            let context = ExtensionServeContext(prebuiltDirectory: prebuilt?.directory, assetHeaders: site.security.assetHeaders(stage: site.stage), stage: site.stage)
            for siteExtension in site.extensions {
                if let response = await siteExtension.respond(to: path, request: request, context: context) {
                    return finish(response, head: isHead)
                }
            }
        }
        if let asset = assets[path], let data = prebuiltFile(String(path.dropFirst())) ?? (try? asset.data()) {
            let etag = "\"" + asset.contentHash + "\""
            let headers = [("Content-Type", asset.contentType), ("ETag", etag)] + site.security.assetHeaders(stage: site.stage)
            if request.header("if-none-match") == etag {
                return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
            }
            return finish(ServedResponse(status: 200, headers: headers, body: data), head: isHead)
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
        if let prebuilt, site.rendering(of: route) == .prerender {
            return finish(servePrebuilt(route, from: prebuilt, request: request), head: isHead)
        }
        do {
            switch try await renderer.render(route, request: request) {
            case .redirect(let target, let permanent):
                return ServedResponse(status: permanent ? 308 : 307, headers: [("Location", locationHeader(target))], body: Data())
            case .page(let page):
                if SecretRegistry.leaks(in: page.html) > 0 {
                    log("\(path) contains the value of a Secret from Env; refusing to send it")
                    return finish(await errorResponse(), head: isHead)
                }
                if !page.contentModelProblems.isEmpty {
                    log("\(path): " + page.contentModelProblems.joined(separator: "; "))
                }
                let body = Data(page.html.utf8)
                let etag = DistIndex.etag(for: body)
                var headers = [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", page.cacheControl), ("ETag", etag)]
                if let modified = page.lastModified { headers.append(("Last-Modified", HTTPDate.string(modified))) }
                headers += site.security.pageHeaders(stage: site.stage, target: .server, basePath: site.basePath, scripts: page.scripts)
                headers = withPageSecurity(headers, for: route) + page.responseHeaders
                if page.isPersonal {
                    // Never stored, so no validator to answer a 304 with.
                    headers.removeAll { $0.0 == "ETag" || $0.0 == "Last-Modified" }
                    return finish(ServedResponse(status: 200, headers: headers, body: body), head: isHead)
                }
                if Self.notModified(request: request, etag: etag, lastModified: page.lastModified) {
                    return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
                }
                return finish(ServedResponse(status: 200, headers: headers, body: body), head: isHead)
            }
        } catch PageError.notFound {
            return finish(await notFound(), head: isHead)
        } catch PageError.unauthorized {
            return plain(401, "Unauthorized")
        } catch {
            // Details are logged, never shown.
            log("\(path) failed: \(error)")
            return finish(await errorResponse(), head: isHead)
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
        response.headers.append(("Content-Length", String(response.body.count)))
        if head { response.body = Data() }
        return response
    }
}
