import Foundation
@testable import SwiftAstro
import SwiftAstroHTTP
import Testing

/// `preview` serves what the static build wrote, and has to agree with the production
/// server about headers and redirects, since both stand in for the deployed site.
@Suite("preview of a real build")
struct PreviewTests {
    @Test func previewMatchesTheProductionServer() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        var site = redirectSite(SiteRedirectTests.standard)
        site.stage = .production
        try await StaticBuilder(site: site, outputDirectory: out).build()
        let server = try SiteServer(site: site, prebuilt: out)
        let preview = try StaticSitePreview(directory: out)
        #expect(preview.headerRules.problems.isEmpty && preview.redirectRules.problems.isEmpty)

        // Pages: the same status and the same security and cache headers.
        for path in ["/", "/items/a%20b/"] {
            let built = await server.respond(method: "GET", path: path)
            let previewed = preview.respond(HTTPRequest(method: "GET", path: path))
            #expect(previewed.status == built.status, "\(path)")
            #expect(previewed.body == built.body, "\(path)")
            // Static hosts get no reporting endpoint, so the server's CSP only adds report-to.
            let csp = try #require(previewed.header("Content-Security-Policy"))
            #expect(built.header("Content-Security-Policy")?.hasPrefix(csp) == true, "\(path)")
            for name in ["Strict-Transport-Security", "X-Frame-Options", "Referrer-Policy", "Permissions-Policy", "Cache-Control"] {
                #expect(previewed.header(name) == built.header(name), "\(path) \(name)")
            }
        }

        // Redirects: the same status and target, with or without the trailing slash.
        for path in ["/go/item", "/go/item/", "/sale", "/old-items/a%20b", "/chat"] {
            let built = await server.respond(method: "GET", path: path)
            let previewed = preview.respond(HTTPRequest(method: "GET", path: path))
            #expect(previewed.status == built.status, "\(path)")
            #expect(previewed.header("Location") == built.header("Location"), "\(path)")
        }

        // The files the build writes beside the pages.
        let sitemap = preview.respond(HTTPRequest(method: "GET", path: "/sitemap.xml"))
        #expect(sitemap.status == 200 && sitemap.header("Content-Type") == "application/xml; charset=utf-8")
        #expect(preview.respond(HTTPRequest(method: "GET", path: "/robots.txt")).header("Content-Type") == "text/plain; charset=utf-8")

        // Not found: the 404 page with status 404.
        let missing = preview.respond(HTTPRequest(method: "GET", path: "/no-such-page/"))
        let serverMissing = await server.respond(method: "GET", path: "/no-such-page/")
        #expect(missing.status == 404 && serverMissing.status == 404)
    }

    /// The site executable has no localhost server: `dev` and `preview` name the tool's
    /// commands, and `serve` without a server names the server package.
    @Test func siteCommandLeavesServingToTheTool() async {
        let site = makeTestSite()
        #expect(await SiteCommand.run(site, arguments: ["dev"]) == 64)
        #expect(await SiteCommand.run(site, arguments: ["preview", "--dist", "/nonexistent-swift-astro-dist"]) == 64)
        #expect(await SiteCommand.run(site, arguments: ["serve"]) == 64)
        #expect(await SiteCommand.run(site, arguments: ["deploy"]) == 64)
    }

    /// A site with a server (swift-astro-server's `ServerCommand`) keeps `dev`, rendering on
    /// request in the development stage on port 4321.
    @Test func devWithAServerRendersOnRequest() async {
        actor Calls { var served: [(String, Int, Stage)] = []; func add(_ call: (String, Int, Stage)) { served.append(call) } }
        let calls = Calls()
        let code = await SiteCommand.run(makeTestSite(), arguments: ["dev"]) { server, host, port in
            await calls.add((host, port, server.site.stage))
        }
        #expect(code == 0)
        let served = await calls.served
        #expect(served.count == 1 && served.first?.0 == "127.0.0.1" && served.first?.1 == 4321)
        if ProcessInfo.processInfo.environment["SWIFT_ASTRO_STAGE"] == nil { #expect(served.first?.2 == .development) }
    }
}
