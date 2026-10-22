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

    @Test func previewWithoutABuildExplainsAndFails() async {
        let site = makeTestSite()
        #expect(await SiteCommand.run(site, arguments: ["preview", "--dist", "/nonexistent-swift-astro-dist"]) == 1)
        #expect(await SiteCommand.run(site, arguments: ["deploy"]) == 64)
    }
}
