import Foundation
@testable import Skerry
import SkerryShared
import Testing

@Suite("Public/ files read from the source folder in skerry dev")
struct DevSourcesTests {
    /// A package's `Public/` folder, and the copy of it a compile put in a resource bundle.
    struct Folders {
        let root = FileManager.default.temporaryDirectory.appending(path: "skerry-dev-\(UUID().uuidString)")
        var source: URL { root.appending(path: "Sources/My_Site/Public") }
        func write(_ text: String, to path: String) throws -> URL {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            return url
        }
    }

    @Test(arguments: ["blog_My_Site.bundle", "blog_My_Site.resources", "blog_My_Site.bundle/Contents/Resources"])
    func anEditIsReadFromTheSource(bundle: String) throws {
        let folders = Folders()
        defer { try? FileManager.default.removeItem(at: folders.root) }
        let bundled = try folders.write("a{}", to: "build/\(bundle)/Public/css/site.css")
        _ = try folders.write("a{}", to: "Sources/My_Site/Public/css/site.css")
        let map = ["My_Site": folders.source.path, "Site": "/nowhere"]
        #expect(DevSources.edited("css/site.css", bundled: bundled, folders: map) == nil)
        _ = try folders.write("b{}", to: "Sources/My_Site/Public/css/site.css")
        #expect(DevSources.edited("css/site.css", bundled: bundled, folders: map) == Data("b{}".utf8))
        // Without `dev`, or for another package's bundle, the compiled copy is the one used.
        #expect(DevSources.edited("css/site.css", bundled: bundled, folders: [:]) == nil)
        #expect(DevSources.edited("css/site.css", bundled: bundled, folders: ["Other": folders.source.path]) == nil)
    }

    @Test func theFoldersComeAsJSON() {
        #expect(DevSources.parse(#"{"Site":"/p/Sources/Site/Public"}"#) == ["Site": "/p/Sources/Site/Public"])
        #expect(DevSources.parse(nil).isEmpty)
        #expect(DevSources.parse("nonsense").isEmpty)
    }

    @Test func aSiteThatServesItselfAddsTheScript() async throws {
        var server = SiteServer(site: makeTestSite())
        let plain = await server.respond(method: "GET", path: "/")
        #expect(!String(decoding: plain.body, as: UTF8.self).contains("EventSource"))
        server.reload = DevReload(port: 4322)
        let page = await server.respond(method: "GET", path: "/", headers: ["If-None-Match": plain.header("ETag") ?? "\"x\""])
        #expect(page.status == 200)
        #expect(String(decoding: page.body, as: UTF8.self).contains("EventSource"))
        #expect(page.header("Content-Security-Policy")?.contains("http://*:4322") == true)
    }
}
