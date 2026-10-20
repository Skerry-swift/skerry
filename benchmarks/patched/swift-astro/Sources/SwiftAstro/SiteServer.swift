import Foundation

/// A response from ``SiteServer``, independent of the HTTP library serving it.
public struct ServedResponse: Sendable {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

    public func header(_ name: String) -> String? {
        headers.first { $0.0.lowercased() == name.lowercased() }?.1
    }
}

/// Answers requests for a site: hashed assets, generated plumbing files, prerendered and
/// on-demand pages, the not-found page and the report endpoint. The Hummingbird adapter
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
        self.assets = Dictionary(uniqueKeysWithValues: site.assets.map { ($0.href, $0) })
        self.prebuilt = nil
    }

    /// Production: serves the output of `StaticBuilder` from `directory` and renders only
    /// on-demand routes. Throws when the directory holds no swift-astro build.
    public init(site: Site<Route>, prebuilt directory: URL) throws {
        self.site = site
        self.renderer = SiteRenderer(site: site)
        self.assets = Dictionary(uniqueKeysWithValues: site.assets.map { ($0.href, $0) })
        self.prebuilt = (directory, try DistIndex.load(from: directory))
    }

    /// True when serving a prebuilt directory.
    public var servesPrebuilt: Bool { prebuilt != nil }

    private func prebuiltFile(_ relative: String) -> Data? {
        guard let prebuilt else { return nil }
        return try? Data(contentsOf: prebuilt.directory.appending(path: relative))
    }

    public func respond(method: String, path: String, query: String? = nil, headers: [String: String] = [:]) async -> ServedResponse {
        let request = RequestInfo(method: method, headers: headers)
        let isHead = method == "HEAD"

        if path == SecurityPolicy.reportPath {
            guard method == "POST" else { return plain(405, "Method Not Allowed") }
            return ServedResponse(status: 204, headers: [("Cache-Control", "no-store")], body: Data())
        }
        guard method == "GET" || isHead else { return plain(405, "Method Not Allowed") }

        if let asset = assets[path], let data = prebuiltFile(String(path.dropFirst())) ?? (try? asset.data()) {
            let etag = "\"" + asset.contentHash + "\""
            let headers = [("Content-Type", asset.contentType), ("ETag", etag)] + site.security.assetHeaders(stage: site.stage)
            if request.header("if-none-match") == etag {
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
            let text = site.robots.render(sitemapURL: site.baseURL + "/sitemap.xml", stage: site.stage)
            return finish(textResponse(text, type: "text/plain; charset=utf-8"), head: isHead)
        }
        if path == "/sitemap.xml" {
            return finish(await sitemapResponse(), head: isHead)
        }

        guard let location = RouteLocation(path: path, query: query) else {
            return finish(await notFound(), head: isHead)
        }
        guard let route = Route(location: location) else {
            // Renamed and removed routes: one permanent hop to where the content lives now.
            if let (_, target) = Route.historicalRedirect(for: location.segments) {
                return ServedResponse(status: 308, headers: [("Location", target.path), ("Cache-Control", "public, max-age=3600")], body: Data())
            }
            return finish(await notFound(), head: isHead)
        }
        // Canonical form: one URL per route, with the trailing slash.
        if route.path != path + (query.map { $0.isEmpty ? "" : "?" + $0 } ?? "") && route.location.segments == location.segments && !path.hasSuffix("/") {
            return ServedResponse(status: 308, headers: [("Location", route.path)], body: Data())
        }
        if let prebuilt, route.rendering == .prerender {
            return finish(servePrebuilt(route, from: prebuilt, request: request), head: isHead)
        }
        do {
            switch try await renderer.render(route, request: request) {
            case .redirect(let target, let permanent):
                return ServedResponse(status: permanent ? 308 : 307, headers: [("Location", target)], body: Data())
            case .page(let page):
                let body = Data(page.html.utf8)
                let etag = DistIndex.etag(for: body)
                let cache = route.rendering == .prerender ? "public, max-age=0, must-revalidate" : "private, no-cache"
                var headers = [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", cache), ("ETag", etag)]
                if let modified = page.lastModified { headers.append(("Last-Modified", HTTPDate.string(modified))) }
                headers += site.security.pageHeaders(stage: site.stage, target: .server)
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
            FileHandle.standardError.write(Data("swift-astro: \(path) failed: \(error)\n".utf8))
            return plain(500, "Internal Server Error")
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
                + site.security.pageHeaders(stage: site.stage, target: .server), body: body)
        }
        var headers = [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "public, max-age=0, must-revalidate"), ("ETag", entry.etag)]
        if let modified = entry.lastModified { headers.append(("Last-Modified", HTTPDate.string(modified))) }
        headers += site.security.pageHeaders(stage: site.stage, target: .server)
        if Self.notModified(request: request, etag: entry.etag, lastModified: entry.lastModified) {
            return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
        }
        return ServedResponse(status: 200, headers: headers, body: body)
    }

    private func prebuiltNotFound() -> ServedResponse {
        ServedResponse(
            status: 404,
            headers: [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-cache")] + site.security.pageHeaders(stage: site.stage, target: .server),
            body: prebuiltFile("404.html") ?? Data("Not Found".utf8)
        )
    }

    private func notFound() async -> ServedResponse {
        if prebuilt != nil { return prebuiltNotFound() }
        guard let page = try? await renderer.renderStatusPage(site.notFound, status: 404) else { return plain(404, "Not Found") }
        return ServedResponse(
            status: 404,
            headers: [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-cache")] + site.security.pageHeaders(stage: site.stage, target: .server),
            body: Data(page.html.utf8)
        )
    }

    private func sitemapResponse() async -> ServedResponse {
        guard let planned = try? await planRoutes(for: site) else { return plain(500, "Internal Server Error") }
        var entries: [SitemapEntry] = []
        for item in planned {
            if case .page(let page)? = try? await renderer.render(item.route), !page.noindex {
                entries.append(SitemapEntry(url: site.url(for: item.route), lastModified: page.sitemapDate))
            }
        }
        let file = Sitemap.files(for: entries, baseURL: site.baseURL)[0]
        return textResponse(file.contents, type: "application/xml; charset=utf-8")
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
