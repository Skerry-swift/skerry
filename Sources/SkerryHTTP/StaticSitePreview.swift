import Foundation
import SkerryShared

/// Serves a built `dist/` folder the way Cloudflare Pages does, so the security headers,
/// cache headers and redirects can be checked in a browser before deploying:
///
/// 1. the first matching `_redirects` rule, even when a file exists at the path;
/// 2. the file: `/about/` serves `about/index.html`, `/about` and `/about/index.html`
///    redirect to `/about/` with 308, and `/terms` serves `terms.html`;
/// 3. otherwise `404.html` with status 404;
/// 4. every matching `_headers` rule on whatever was served (not on redirects).
///
/// `_headers`, `_redirects` and dot files other than `/.well-known/` are never served. Both rule files are read again
/// on each request, so a rebuild shows up without restarting.
///
/// A site hosted under a path (`Site(url: "https://user.github.io/repo")`) is served under
/// that path, `/repo/`, as its host will serve it; requests outside it are not found.
public struct StaticSitePreview: Sendable {
    public let directory: URL
    /// The URL path the folder is served under: the site's base path, which the build
    /// records in `.skerry-build`, or empty.
    public let basePath: String

    public init(directory: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw LocalServerError(description: "\(directory.path) does not exist. Build the site first: `swift run skerry build`, or `swift run -c release <YourSite> build`.")
        }
        self.directory = directory.standardizedFileURL
        self.basePath = Self.basePath(in: directory)
    }

    static func basePath(in directory: URL) -> String {
        guard let data = try? Data(contentsOf: directory.appending(path: ".skerry-build")),
              let index = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        return index["basePath"] as? String ?? ""
    }

    /// The address of the site's root page on `server`.
    public func url(on server: LocalHTTPServer) -> String {
        String(server.url.dropLast()) + basePath + "/"
    }

    /// Serves `directory` until the process is stopped; returns an exit code on failure.
    /// The `skerry` tool's `preview` runs this; its `dev` serves its own output the same way.
    public static func serve(directory: URL, host: String = "127.0.0.1", port: Int = 4321) async -> Int32 {
        do {
            let preview = try StaticSitePreview(directory: directory)
            let server = try LocalHTTPServer(host: host, port: port)
            print("skerry: previewing \(preview.directory.path) at \(preview.url(on: server)) with the host's rules (Control-C stops)")
            for line in preview.summary { print("  \(line)") }
            fflush(nil)
            await server.run { preview.respond($0) }
            return 0
        } catch {
            FileHandle.standardError.write(Data("skerry: \(error)\n".utf8))
            return 1
        }
    }

    public var headerRules: HeaderRules { HeaderRules(parsing: text("_headers")) }
    public var redirectRules: RedirectRules { RedirectRules(parsing: text("_redirects")) }

    /// What the preview found, for the startup message.
    public var summary: [String] {
        let headers = headerRules, redirects = redirectRules
        var lines = ["\(headers.count) header rules from _headers, \(redirects.count) redirects from _redirects"]
        if !FileManager.default.fileExists(atPath: directory.appending(path: "_headers").path) {
            lines.append("no _headers file: the site was built with .metaFallback, or for a host without header files")
        }
        lines += headers.problems + redirects.problems
        let all = headers.headers(for: basePath + "/").map { "\($0.0): \($0.1)" }.joined(separator: "\n").lowercased()
        if all.contains("strict-transport-security") || all.contains("upgrade-insecure-requests") {
            lines.append("this is a production build: browsers ignore HSTS over plain http, and Chromium does not upgrade requests to 127.0.0.1, so the rest of the headers apply as they will when deployed")
        }
        return lines
    }

    public func respond(_ request: HTTPRequest) -> HTTPResponse {
        guard request.method == "GET" || request.method == "HEAD" else {
            return HTTPResponse(status: 405, headers: [("Allow", "GET, HEAD"), ("Content-Type", "text/plain; charset=utf-8")], body: Data("Method Not Allowed\n".utf8))
        }
        // Rules match the URL as sent, so captures stay percent-encoded in the target;
        // files are looked up by the decoded path.
        let path = request.path.removingPercentEncoding ?? request.path
        guard let sitePath = folderPath(path) else {
            if !basePath.isEmpty, path == basePath {
                let query = request.query.map { $0.isEmpty ? "" : "?" + $0 } ?? ""
                return HTTPResponse(status: 308, headers: [("Location", basePath + "/" + query)])
            }
            return HTTPResponse(status: 404, headers: [("Content-Type", "text/plain; charset=utf-8")], body: Data("Not Found: the site is served under \(basePath)/\n".utf8))
        }

        if let redirect = redirectRules.match(path: request.path, query: request.query) {
            if redirect.status != 200 {
                return HTTPResponse(status: redirect.status, headers: [("Location", redirect.target)])
            }
            // A rewrite: serve the target's file under the requested URL.
            let target = redirect.target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
            var resolved = folderPath(target).flatMap(resolve)
            // `/index.html` and `/about` name a file through its canonical URL.
            if case .redirect(let canonical)? = resolved { resolved = resolve(canonical) }
            if case .file(let url)? = resolved {
                return finish(serve(url, status: 200, request: request), path: path)
            }
        }

        switch resolve(sitePath) {
        case .file(let url):
            return finish(serve(url, status: 200, request: request), path: path)
        case .redirect(let location):
            let query = request.query.map { $0.isEmpty ? "" : "?" + $0 } ?? ""
            return HTTPResponse(status: 308, headers: [("Location", basePath + location + query)])
        case nil:
            let notFound = directory.appending(path: "404.html")
            if FileManager.default.fileExists(atPath: notFound.path) {
                var response = serve(notFound, status: 404, request: request)
                response.headers.removeAll { $0.0 == "ETag" }
                return finish(response, path: path)
            }
            return HTTPResponse(status: 404, headers: [("Content-Type", "text/plain; charset=utf-8")], body: Data("Not Found\n".utf8))
        }
    }

    /// The path inside the folder for a URL path under `basePath`.
    private func folderPath(_ path: String) -> String? {
        guard path.hasPrefix(basePath) else { return nil }
        let rest = path.dropFirst(basePath.count)
        return rest.hasPrefix("/") ? String(rest) : nil
    }

    enum Resolved: Equatable {
        case file(URL)
        case redirect(String)
    }

    /// Maps a URL path to a file in the directory, or to the canonical URL to redirect to.
    func resolve(_ path: String) -> Resolved? {
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        // Nothing outside the folder, no dot files other than /.well-known/ (RFC 8615), no
        // host configuration files.
        if segments.enumerated().contains(where: { $0.element == ".." || ($0.element.hasPrefix(".") && !($0.offset == 0 && $0.element == ".well-known")) }) { return nil }
        if segments.count == 1, ["_headers", "_redirects", "_routes.json"].contains(segments[0]) { return nil }
        let base = segments.reduce(directory) { $0.appending(path: $1) }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false

        if path.hasSuffix("/") {
            let index = base.appending(path: "index.html")
            return fm.fileExists(atPath: index.path) ? .file(index) : nil
        }
        if segments.last == "index.html" {
            return fm.fileExists(atPath: base.path) ? .redirect("/" + segments.dropLast().map { $0 + "/" }.joined()) : nil
        }
        if fm.fileExists(atPath: base.path, isDirectory: &isDirectory) {
            if !isDirectory.boolValue {
                if base.pathExtension == "html", segments.last != "404.html" {
                    return .redirect(String(path.dropLast(5)))
                }
                return .file(base)
            }
            return fm.fileExists(atPath: base.appending(path: "index.html").path) ? .redirect(path + "/") : nil
        }
        let html = base.appendingPathExtension("html")
        if !segments.isEmpty, fm.fileExists(atPath: html.path) { return .file(html) }
        return nil
    }

    private func serve(_ url: URL, status: Int, request: HTTPRequest) -> HTTPResponse {
        guard let data = try? Data(contentsOf: url) else { return HTTPResponse(status: 500) }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let etag = "\"\(String(data.count, radix: 16))-\(String(Int(modified * 1000), radix: 16))\""
        let headers = [("Content-Type", Self.contentType(url.pathExtension)), ("ETag", etag)]
        if status == 200, request.headers["if-none-match"] == etag {
            return HTTPResponse(status: 304, headers: [("ETag", etag)])
        }
        if status == 200, let range = ByteRange.resolve(request.headers["range"], count: data.count) {
            guard !range.isEmpty else { return HTTPResponse(status: 416, headers: [("Content-Range", "bytes */\(data.count)")]) }
            let part = Data(data.dropFirst(range.lowerBound).prefix(range.count))
            return HTTPResponse(status: 206, headers: headers + [("Accept-Ranges", "bytes"), ("Content-Range", "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(data.count)")], body: part)
        }
        return HTTPResponse(status: status, headers: headers, body: data)
    }

    /// Adds the `_headers` rules for the requested path, replacing the file's own value of a
    /// header a rule sets (such as `Content-Type`), and the host's default `Cache-Control`
    /// when no rule set one.
    private func finish(_ response: HTTPResponse, path: String) -> HTTPResponse {
        var response = response
        let rules = headerRules.headers(for: path)
        response.headers.removeAll { header in rules.contains { $0.0.lowercased() == header.0.lowercased() } }
        response.headers += rules
        if response.header("Cache-Control") == nil {
            response.headers.append(("Cache-Control", "public, max-age=0, must-revalidate"))
        }
        return response
    }

    private func text(_ name: String) -> String {
        (try? String(contentsOf: directory.appending(path: name), encoding: .utf8)) ?? ""
    }

    static func contentType(_ pathExtension: String) -> String {
        switch pathExtension.lowercased() {
        case "html", "htm": "text/html; charset=utf-8"
        case "css": "text/css; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "json", "map": "application/json; charset=utf-8"
        case "webmanifest": "application/manifest+json; charset=utf-8"
        case "xml": "application/xml; charset=utf-8"
        case "txt": "text/plain; charset=utf-8"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "avif": "image/avif"
        case "ico": "image/x-icon"
        case "woff": "font/woff"
        case "woff2": "font/woff2"
        case "wasm": "application/wasm"
        case "mp4", "m4v": "video/mp4"
        case "webm": "video/webm"
        case "vtt": "text/vtt; charset=utf-8"
        case "pdf": "application/pdf"
        default: "application/octet-stream"
        }
    }
}
