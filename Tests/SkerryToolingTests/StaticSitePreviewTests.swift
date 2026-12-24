import Foundation
@testable import SkerryHTTP
import Testing
#if canImport(Glibc)
import Glibc
private let streamType = Int32(SOCK_STREAM.rawValue)
#else
import Darwin
private let streamType = SOCK_STREAM
#endif

@Suite("Preview of a built folder")
struct StaticSitePreviewTests {
    /// A small `dist/` shaped like the static builder's output.
    static func makeDist() throws -> URL {
        let dist = FileManager.default.temporaryDirectory.appending(path: "skerry-preview-\(UUID().uuidString)")
        let files: [String: String] = [
            "index.html": "<h1>Home</h1>",
            "about/index.html": "<h1>About</h1>",
            "terms.html": "<h1>Terms</h1>",
            "404.html": "<h1>Not found</h1>",
            "_skerry/styles.abc.css": "body{}",
            "_skerry/logo.abc.svg": "<svg/>",
            "go/item/index.html": "<meta http-equiv=refresh>",
            ".skerry-build": "{}",
            "_headers": HostRulesTests.headers + "\n/about/\n  Cache-Control: public, max-age=3600\n",
            "_redirects": "/go/item /about/ 308\n/sale / 307\n/old/* /about/ 301\n/app/* /index.html 200\n",
        ]
        for (path, text) in files {
            let url = dist.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return dist
    }

    func get(_ preview: StaticSitePreview, _ path: String, query: String? = nil, method: String = "GET", headers: [String: String] = [:]) -> HTTPResponse {
        preview.respond(HTTPRequest(method: method, path: path, query: query, headers: headers))
    }

    @Test func servesPagesWithTheirHeaders() throws {
        let dist = try Self.makeDist()
        defer { try? FileManager.default.removeItem(at: dist) }
        let preview = try StaticSitePreview(directory: dist)

        let home = get(preview, "/")
        #expect(home.status == 200)
        #expect(String(decoding: home.body, as: UTF8.self) == "<h1>Home</h1>")
        #expect(home.header("Content-Type") == "text/html; charset=utf-8")
        #expect(home.header("Content-Security-Policy") == "default-src 'self'")
        // The host's default, since no rule sets one for /.
        #expect(home.header("Cache-Control") == "public, max-age=0, must-revalidate")

        let about = get(preview, "/about/")
        #expect(about.header("Cache-Control") == "public, max-age=3600")
        #expect(about.header("X-Frame-Options") == "DENY")

        let css = get(preview, "/_skerry/styles.abc.css")
        #expect(css.header("Content-Type") == "text/css; charset=utf-8")
        #expect(css.header("Cache-Control") == "public, max-age=31536000, immutable")
        #expect(get(preview, "/_skerry/logo.abc.svg").header("Content-Type") == "image/svg+xml")
    }

    @Test func servesABasePathBuildUnderItsPath() throws {
        let dist = FileManager.default.temporaryDirectory.appending(path: "skerry-preview-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dist) }
        let files: [String: String] = [
            "index.html": "<h1>Home</h1>",
            "about/index.html": "<h1>About</h1>",
            "404.html": "<h1>Not found</h1>",
            ".skerry-build": #"{"basePath": "/repo", "pages": {}}"#,
            "_headers": "/repo/*\n  X-Frame-Options: DENY\n",
            "_redirects": "/repo/go/item /repo/about/ 308\n/repo/app/* /repo/index.html 200\n",
        ]
        for (path, text) in files {
            let url = dist.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let preview = try StaticSitePreview(directory: dist)
        #expect(preview.basePath == "/repo")

        let home = get(preview, "/repo/")
        #expect(home.status == 200 && String(decoding: home.body, as: UTF8.self) == "<h1>Home</h1>")
        #expect(home.header("X-Frame-Options") == "DENY")
        #expect(get(preview, "/repo").header("Location") == "/repo/")
        #expect(get(preview, "/repo/about").header("Location") == "/repo/about/")
        #expect(get(preview, "/repo/go/item").header("Location") == "/repo/about/")
        #expect(String(decoding: get(preview, "/repo/app/x").body, as: UTF8.self) == "<h1>Home</h1>")
        #expect(get(preview, "/repo/nowhere/").status == 404)
        #expect(get(preview, "/").status == 404)
        #expect(get(preview, "/about/").status == 404)
    }

    @Test func prettyURLsRedirectToTheCanonicalForm() throws {
        let dist = try Self.makeDist()
        defer { try? FileManager.default.removeItem(at: dist) }
        let preview = try StaticSitePreview(directory: dist)
        #expect(get(preview, "/about").status == 308)
        #expect(get(preview, "/about", query: "a=1").header("Location") == "/about/?a=1")
        #expect(get(preview, "/about/index.html").header("Location") == "/about/")
        #expect(get(preview, "/index.html").header("Location") == "/")
        #expect(String(decoding: get(preview, "/terms").body, as: UTF8.self) == "<h1>Terms</h1>")
        #expect(get(preview, "/terms.html").header("Location") == "/terms")
    }

    @Test func redirectsComeBeforeFiles() throws {
        let dist = try Self.makeDist()
        defer { try? FileManager.default.removeItem(at: dist) }
        let preview = try StaticSitePreview(directory: dist)
        // go/item/index.html exists (the meta-refresh page), but the rule wins, as on Cloudflare.
        let item = get(preview, "/go/item/")
        #expect(item.status == 308 && item.header("Location") == "/about/")
        // Redirects carry no _headers rules.
        #expect(item.header("Content-Security-Policy") == nil)
        #expect(get(preview, "/sale").status == 307)
        #expect(get(preview, "/old/a/b").header("Location") == "/about/")
        // A 200 rule serves the target under the requested URL.
        let rewrite = get(preview, "/app/settings")
        #expect(rewrite.status == 200 && String(decoding: rewrite.body, as: UTF8.self) == "<h1>Home</h1>")
    }

    @Test func missingPagesGetThe404PageWithHeaders() throws {
        let dist = try Self.makeDist()
        defer { try? FileManager.default.removeItem(at: dist) }
        let preview = try StaticSitePreview(directory: dist)
        let missing = get(preview, "/nowhere/")
        #expect(missing.status == 404)
        #expect(String(decoding: missing.body, as: UTF8.self) == "<h1>Not found</h1>")
        #expect(missing.header("Content-Security-Policy") == "default-src 'self'")
        // Host files, dot files and paths outside the folder are never served.
        for path in ["/_headers", "/_redirects", "/.skerry-build", "/../index.html", "/_skerry/../../etc/passwd"] {
            #expect(get(preview, path).status == 404, "\(path)")
        }
    }

    @Test func servesWellKnownFilesWithTheirRuleContentType() throws {
        let dist = FileManager.default.temporaryDirectory.appending(path: "skerry-preview-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dist) }
        let files: [String: String] = [
            ".well-known/apple-app-site-association": #"{"applinks":{}}"#,
            ".well-known/.hidden": "no",
            ".git/config": "no",
            "_headers": "/.well-known/apple-app-site-association\n  Content-Type: application/json\n",
        ]
        for (path, text) in files {
            let url = dist.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let preview = try StaticSitePreview(directory: dist)
        let aasa = get(preview, "/.well-known/apple-app-site-association")
        #expect(aasa.status == 200)
        // The rule's value replaces the one the missing extension implies, rather than adding a second.
        #expect(aasa.headers.filter { $0.0.lowercased() == "content-type" }.map { $0.1 } == ["application/json"])
        for path in ["/.well-known/.hidden", "/.git/config", "/a/.well-known/apple-app-site-association"] {
            #expect(get(preview, path).status == 404, "\(path)")
        }
    }

    @Test func conditionalHeadAndOtherMethods() throws {
        let dist = try Self.makeDist()
        defer { try? FileManager.default.removeItem(at: dist) }
        let preview = try StaticSitePreview(directory: dist)
        let etag = try #require(get(preview, "/").header("ETag"))
        #expect(get(preview, "/", headers: ["if-none-match": etag]).status == 304)
        #expect(get(preview, "/", method: "POST").status == 405)
        #expect(get(preview, "/", method: "HEAD").status == 200)
    }

    @Test func summaryReportsRulesAndProductionHeaders() throws {
        let dist = try Self.makeDist()
        defer { try? FileManager.default.removeItem(at: dist) }
        let preview = try StaticSitePreview(directory: dist)
        #expect(preview.summary.first == "4 header rules from _headers, 4 redirects from _redirects")
        #expect(!preview.summary.contains { $0.contains("production build") })
        try Data("/*\n  Strict-Transport-Security: max-age=1\n".utf8).write(to: dist.appending(path: "_headers"))
        #expect(preview.summary.contains { $0.contains("production build") })
    }

    @Test func aMissingFolderSaysHowToBuild() {
        #expect(throws: LocalServerError.self) {
            try StaticSitePreview(directory: URL(fileURLWithPath: "/nonexistent-skerry-dist"))
        }
    }
}

@Suite("Local HTTP server", .serialized)
struct LocalHTTPServerTests {
    /// Sends raw bytes and reads until the server closes the connection. A raw client, so
    /// redirects are not followed and malformed requests can be sent.
    static func exchange(port: Int, _ request: String) throws -> String {
        let fd = try connection(port: port, sending: request)
        defer { close(fd) }
        var out = [UInt8](), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count <= 0 { break }
            out += buffer[0..<count]
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Opens a connection and sends `request`; the caller reads from it and closes it.
    static func connection(port: Int, sending request: String) throws -> Int32 {
        let fd = Glue.socket(AF_INET, streamType, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(connected == 0, "connect: \(Glue.lastError)")
        let bytes = Array(request.utf8)
        _ = bytes.withUnsafeBytes { Glue.send(fd, $0.baseAddress, $0.count) }
        return fd
    }

    @Test func servesRequestsOverASocket() async throws {
        let server = try LocalHTTPServer(port: 0, log: false)
        defer { server.stop() }
        #expect(server.port > 0)
        #expect(server.url == "http://127.0.0.1:\(server.port)/")
        server.start { request in
            HTTPResponse(status: request.path == "/" ? 200 : 308,
                         headers: [("Content-Type", "text/plain"), ("X-Query", request.query ?? "-"), ("X-Accept", request.headers["accept"] ?? "-")],
                         body: Data("hello".utf8))
        }
        let response = try Self.exchange(port: server.port, "GET /?a=1 HTTP/1.1\r\nHost: x\r\nAccept: text/html\r\n\r\n")
        #expect(response.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(response.contains("X-Query: a=1\r\n"))
        #expect(response.contains("X-Accept: text/html\r\n"))
        #expect(response.contains("Content-Length: 5\r\nConnection: close\r\n\r\nhello"))

        let head = try Self.exchange(port: server.port, "HEAD /x HTTP/1.1\r\nHost: x\r\n\r\n")
        #expect(head.hasPrefix("HTTP/1.1 308 Permanent Redirect\r\n"))
        #expect(head.hasSuffix("\r\n\r\n"), "HEAD has no body")

        let bad = try Self.exchange(port: server.port, "nonsense\r\n\r\n")
        #expect(bad.hasPrefix("HTTP/1.1 400 Bad Request\r\n"))

        // A POST body (a CSP report, say) is read whole, so closing the socket does not reset it.
        let post = try Self.exchange(port: server.port, "POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 4\r\n\r\n{}{}")
        #expect(post.hasPrefix("HTTP/1.1 200 OK\r\n"))
    }

    @Test func requestBodiesReachTheHandler() throws {
        let server = try LocalHTTPServer(port: 0, log: false)
        defer { server.stop() }
        server.start { request in
            HTTPResponse(status: 200, headers: [("X-Length", String(request.body.count))], body: request.body)
        }
        let form = "email=a%40example.com&name=Ann"
        let posted = try Self.exchange(port: server.port, "POST /subscribe/ HTTP/1.1\r\nHost: x\r\nContent-Type: application/x-www-form-urlencoded\r\nContent-Length: \(form.utf8.count)\r\n\r\n\(form)")
        #expect(posted.contains("X-Length: \(form.utf8.count)\r\n"))
        #expect(posted.hasSuffix("\r\n\r\n" + form))

        // Larger than the head's read buffer, so most of it arrives after the head.
        let large = String(repeating: "x", count: 200_000)
        let big = try Self.exchange(port: server.port, "POST / HTTP/1.1\r\nHost: x\r\nContent-Length: \(large.utf8.count)\r\n\r\n\(large)")
        #expect(big.contains("X-Length: 200000\r\n"))

        let get = try Self.exchange(port: server.port, "GET / HTTP/1.1\r\nHost: x\r\n\r\n")
        #expect(get.contains("X-Length: 0\r\n"))
    }

    @Test func bodiesTooLargeOrWithoutALengthAreRefused() throws {
        let server = try LocalHTTPServer(port: 0, log: false)
        defer { server.stop() }
        server.start { _ in HTTPResponse(status: 200) }
        let tooLarge = try Self.exchange(port: server.port, "POST / HTTP/1.1\r\nHost: x\r\nContent-Length: \(LocalHTTPServer.maxBodySize + 1)\r\n\r\n")
        #expect(tooLarge.hasPrefix("HTTP/1.1 413 Content Too Large\r\n"))
        let chunked = try Self.exchange(port: server.port, "POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n")
        #expect(chunked.hasPrefix("HTTP/1.1 411 Length Required\r\n"))
        let negative = try Self.exchange(port: server.port, "POST / HTTP/1.1\r\nHost: x\r\nContent-Length: -1\r\n\r\n")
        #expect(negative.hasPrefix("HTTP/1.1 400 Bad Request\r\n"))
    }

    @Test func aTakenPortSaysWhatToDo() throws {
        let first = try LocalHTTPServer(port: 0, log: false)
        defer { first.stop() }
        #expect {
            try LocalHTTPServer(port: first.port, log: false)
        } throws: { error in
            "\(error)".contains("port \(first.port) on 127.0.0.1 is already in use; pass --port")
        }
    }

    @Test func requestHeadsParse() {
        let request = HTTPRequest(head: "GET /a%20b/?q=1&r=2 HTTP/1.1\r\nHost: localhost\r\nIf-None-Match: \"x\"")
        #expect(request?.path == "/a%20b/")
        #expect(request?.query == "q=1&r=2")
        #expect(request?.headers["if-none-match"] == "\"x\"")
        #expect(HTTPRequest(head: "GET http://evil/ HTTP/1.1") == nil)
        #expect(HTTPRequest(head: "GET / SPDY") == nil)
    }
}
