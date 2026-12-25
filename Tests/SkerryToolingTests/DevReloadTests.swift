import Foundation
@testable import SkerryHTTP
import SkerryScaffold
import SkerryShared
import Testing
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif

@Suite("Following a save in skerry dev")
struct DevReloadTests {
    let reload = DevReload(port: 4322)

    @Test func theScriptGoesLastInTheBodyAndThePolicyAllowsOnlyIt() {
        var headers = [("Content-Type", "text/html; charset=utf-8"), ("ETag", "\"1\""), ("Cache-Control", "public, max-age=60"),
                       ("Content-Security-Policy", "default-src 'self'; script-src 'none'; style-src 'self'")]
        var body = Array("<body><pre>&lt;/body></pre><p>Hi</p></body></html>".utf8)
        reload.apply(headers: &headers, body: &body)
        #expect(String(decoding: body, as: UTF8.self) == "<body><pre>&lt;/body></pre><p>Hi</p><script>\(reload.script)</script></body></html>")
        let hash = "'sha256-" + SHA256.base64(Array(reload.script.utf8)) + "'"
        #expect(headers.map { "\($0.0): \($0.1)" } == [
            "Content-Type: text/html; charset=utf-8",
            "Content-Security-Policy: default-src 'self'; script-src \(hash); style-src 'self'; connect-src 'self' http://*:4322",
            "Cache-Control: no-store",
        ])
    }

    @Test func aPagesOwnScriptsAndConnectionsStayAllowed() {
        let policy = reload.allowingScript(in: "script-src 'sha256-abc'; connect-src https://api.example.com")
        #expect(policy.hasPrefix("script-src 'sha256-abc' 'sha256-"))
        #expect(policy.hasSuffix("connect-src https://api.example.com 'self' http://*:4322"))
    }

    @Test func aPolicyInAMetaTagChangesToo() {
        let page = #"<head><meta http-equiv="Content-Security-Policy" content="script-src 'none'"></head><body></body>"#
        let changed = String(decoding: reload.addingScript(to: Array(page.utf8)), as: UTF8.self)
        #expect(changed.contains(#"content="script-src 'sha256-"#))
        #expect(!changed.contains("'none'"))
    }

    @Test func onlyPagesChange() {
        var headers = [("Content-Type", "text/css"), ("ETag", "\"1\"")]
        var body = Array("a{}</body>".utf8)
        reload.apply(headers: &headers, body: &body)
        #expect(headers.count == 2)
        #expect(body == Array("a{}</body>".utf8))
    }

    @Test func whatASaveNeeds() {
        let folders = ["/p/Sources/Site"], old = Date(timeIntervalSince1970: 1), new = Date(timeIntervalSince1970: 2)
        let css = "/p/Sources/Site/Public/styles.css", svg = "/p/Sources/Site/Public/logo.svg", swift = "/p/Sources/Site/Pages.swift"
        let before = [css: old, svg: old, swift: old]
        func change(_ paths: String...) -> DevChange? {
            DevChange(from: before, to: before.merging(paths.map { ($0, new) }) { $1 }, targetFolders: folders)
        }
        #expect(change() == nil)
        #expect(change(css) == .files(stylesOnly: true))
        #expect(change(css, svg) == .files(stylesOnly: false))
        #expect(change(css, swift) == .compile)
        // A new or deleted file changes the generated symbols.
        #expect(change("/p/Sources/Site/Public/new.css") == .compile)
        #expect(DevChange(from: before, to: [css: old, swift: old], targetFolders: folders) == .compile)
        #expect(change("/p/Sources/Site/PublicPages.swift") == .compile)
        // Content is read by the program itself, so a new or deleted entry needs no compile.
        #expect(change("/p/Sources/Site/Content/posts/new.md") == .files(stylesOnly: false))
        #expect(change("/p/Sources/Site/Content/posts/new.md", swift) == .compile)
    }

    @Test func aBrowserHearsEachEvent() throws {
        let server = try ReloadServer(host: "127.0.0.1", port: 0)
        let port = try #require(server.environment[DevReload.portVariable].flatMap { Int($0) })
        // By hand, since URLSession on Linux cannot read a response as it arrives.
        let fd = try LocalHTTPServerTests.connection(port: port, sending: "GET / HTTP/1.1\r\nHost: x\r\n\r\n")
        defer { close(fd) }
        var text = "", buffer = [UInt8](repeating: 0, count: 4096)
        func read(until end: String) {
            while !text.contains(end) {
                let count = recv(fd, &buffer, buffer.count, 0)
                guard count > 0 else { return }
                text += String(decoding: buffer[0..<count], as: UTF8.self)
            }
        }
        read(until: "retry: 500\n\n")
        #expect(text.contains("Content-Type: text/event-stream\r\n"))
        #expect(!text.contains("Content-Length"))
        text = ""
        server.send(stylesOnly: true)
        server.send()
        read(until: "reload\ndata:\n\n")
        #expect(text == "event: styles\ndata:\n\nevent: reload\ndata:\n\n")
        // Stopping ends the connection.
        server.stop()
        #expect(recv(fd, &buffer, buffer.count, 0) == 0)
    }

    /// Closing a server's socket while its thread still used it let that thread take the
    /// connections of whichever server got the same descriptor next.
    @Test func aStoppedServerTakesNoOtherServersConnections() throws {
        for round in 0..<50 {
            let stopped = try LocalHTTPServer(host: "127.0.0.1", port: 0, log: false)
            stopped.start { _ in HTTPResponse(status: 500) }
            stopped.stop()
            stopped.stop()
            let running = try LocalHTTPServer(host: "127.0.0.1", port: 0, log: false)
            defer { running.stop() }
            running.start { _ in HTTPResponse(status: 200) }
            let fd = try LocalHTTPServerTests.connection(port: running.port, sending: "GET / HTTP/1.1\r\nHost: x\r\n\r\n")
            defer { close(fd) }
            var buffer = [UInt8](repeating: 0, count: 256)
            let count = recv(fd, &buffer, buffer.count, 0)
            try #require(String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self).hasPrefix("HTTP/1.1 200 "), "round \(round)")
        }
    }

    @Test func aTakenPortFallsBackToAFreeOne() throws {
        let first = try ReloadServer(host: "127.0.0.1", port: 0)
        defer { first.stop() }
        let port = try #require(first.environment[DevReload.portVariable].flatMap { Int($0) })
        #expect(LocalHTTPServer.isListening(host: "127.0.0.1", port: port))
        let second = try ReloadServer(host: "127.0.0.1", port: port)
        defer { second.stop() }
        #expect(second.environment != first.environment)
    }

    @Test func aBuiltFolderIsServedWithTheScriptEveryTime() throws {
        let dist = try StaticSitePreviewTests.makeDist()
        defer { try? FileManager.default.removeItem(at: dist) }
        try Data("<body>Home</body>".utf8).write(to: dist.appending(path: "index.html"))
        let preview = try StaticSitePreview(directory: dist)
        let server = try ReloadServer(host: "127.0.0.1", port: 0)
        defer { server.stop() }
        let etag = try #require(preview.respond(HTTPRequest(method: "GET", path: "/")).header("ETag"))
        // A 304 would leave the browser with a page that listens to a closed port.
        let page = server.respond(HTTPRequest(method: "GET", path: "/", headers: ["if-none-match": etag]), with: preview.respond)
        #expect(page.status == 200)
        #expect(String(decoding: page.body, as: UTF8.self).contains("new EventSource"))
        // The files themselves never hold it.
        #expect(try String(contentsOf: dist.appending(path: "index.html"), encoding: .utf8) == "<body>Home</body>")
    }
}
