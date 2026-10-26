import Foundation
@testable import SwiftAstro
import Testing

extension PublicAsset {
    static let testAppSiteAssociation = PublicAsset(source: "well-known/apple-app-site-association", contents: Data(#"{"applinks":{"details":[]}}"#.utf8))
    static let testAdsTxt = PublicAsset(source: "ads.txt", contents: Data("example.com, pub-1, DIRECT\n".utf8))
    static let testKit = PublicAsset(source: "press/kit.pdf", contents: Data("%PDF-1.7\n".utf8))
}

func fixedFileSite(_ files: [FixedFile], redirects: [SiteRedirect<TestRoute>] = []) -> Site<TestRoute> {
    var site = makeTestSite()
    site.assets = [.testAppSiteAssociation, .testAdsTxt, .testKit]
    site.fixedFiles = files
    site.redirects = redirects
    return site
}

@Suite("Site(fixedFiles:)")
struct FixedFileTests {
    static let standard: [FixedFile] = [
        .at("/.well-known/apple-app-site-association", .testAppSiteAssociation, contentType: "application/json"),
        .at("/ads.txt", .testAdsTxt),
        .at("/press-kit.pdf", .testKit),
    ]

    @Test func contentTypeComesFromTheExtensionUnlessGiven() {
        #expect(Self.standard.map(\.contentType) == ["application/json", "text/plain; charset=utf-8", "application/pdf"])
    }

    @Test func serverAnswersAtTheFixedPathAndRevalidates() async {
        let server = SiteServer(site: fixedFileSite(Self.standard))
        let aasa = await server.respond(method: "GET", path: "/.well-known/apple-app-site-association")
        #expect(aasa.status == 200)
        #expect(aasa.body == (try? PublicAsset.testAppSiteAssociation.data()))
        #expect(aasa.header("Content-Type") == "application/json")
        #expect(aasa.header("Cache-Control") == "public, max-age=0, must-revalidate")
        #expect(aasa.header("X-Content-Type-Options") == "nosniff")
        let etag = "\"" + PublicAsset.testAppSiteAssociation.contentHash + "\""
        #expect(aasa.header("ETag") == etag)
        let cached = await server.respond(method: "GET", path: "/.well-known/apple-app-site-association", headers: ["If-None-Match": etag])
        #expect(cached.status == 304 && cached.body.isEmpty)
        let head = await server.respond(method: "HEAD", path: "/ads.txt")
        #expect(head.status == 200 && head.body.isEmpty && head.header("Content-Length") == "27")
        // The hashed copy is still served, and nothing else answers at the source's own path.
        #expect(await server.respond(method: "GET", path: PublicAsset.testKit.href).status == 200)
        #expect(await server.respond(method: "GET", path: "/press/kit.pdf").status == 404)
        #expect(await server.respond(method: "GET", path: "/ads.txt/").status == 404)
    }

    @Test func buildWritesFilesAndHeaderRules() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let site = fixedFileSite(Self.standard)
        let report = try await StaticBuilder(site: site, outputDirectory: out).build()
        #expect(report.files.contains(".well-known/apple-app-site-association"))
        #expect(try Data(contentsOf: out.appending(path: ".well-known/apple-app-site-association")) == PublicAsset.testAppSiteAssociation.data())
        #expect(try Data(contentsOf: out.appending(path: "press-kit.pdf")) == PublicAsset.testKit.data())
        let headers = try String(contentsOf: out.appending(path: "_headers"), encoding: .utf8)
        #expect(headers.contains("\n/.well-known/apple-app-site-association\n  Content-Type: application/json\n  Cache-Control: public, max-age=0, must-revalidate\n"))
        #expect(headers.contains("\n/ads.txt\n  Content-Type: text/plain; charset=utf-8\n"))

        // Production serves the built copy.
        let server = try SiteServer(site: site, prebuilt: out)
        let ads = await server.respond(method: "GET", path: "/ads.txt")
        #expect(ads.status == 200)
        #expect(try ads.body == PublicAsset.testAdsTxt.data())

        // A file dropped from the list is removed by the next build.
        try await StaticBuilder(site: fixedFileSite([]), outputDirectory: out).build()
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "ads.txt").path))
    }

    @Test(arguments: [
        ([FixedFile.at("/ads.txt", .testAdsTxt), .at("/ads.txt", .testKit)], [SiteRedirect<TestRoute>](), "fixed file /ads.txt is declared twice in Site(fixedFiles:)"),
        ([.at("/_astro/ads.txt", .testAdsTxt)], [], "fixed file /_astro/ads.txt is under /_astro/, which holds the build's hashed assets"),
        ([.at("/sale", .testAdsTxt)], [.temporary("/sale", to: .home)], "fixed file /sale is also a redirect (in Site(redirects:) or route history)"),
        ([.at("/old/kit.pdf", .testKit)], [.permanent("/old/:name", to: { _ in .home })], "fixed file /old/kit.pdf is also a redirect (in Site(redirects:) or route history)"),
    ])
    func declarationErrors(files: [FixedFile], redirects: [SiteRedirect<TestRoute>], message: String) async throws {
        let error = await #expect(throws: SiteBuildError.self) {
            _ = try await StaticBuilder(site: fixedFileSite(files, redirects: redirects), outputDirectory: scratch()).build()
        }
        #expect(error?.problems.contains(message) == true, "\(error?.problems ?? [])")
    }

    @Test(arguments: [
        ("/robots.txt", "fixed file /robots.txt would replace /robots.txt, which the build writes"),
        ("/_headers", "fixed file /_headers would replace /_headers, which the build writes"),
        ("/index.html", "fixed file /index.html would replace /index.html, which the build writes"),
        ("/items", "fixed file /items is a folder the build writes into"),
        ("/404.html/x", "fixed file /404.html/x is inside /404.html, which the build writes as a file"),
    ])
    func collisionsWithBuiltFiles(path: String, message: String) async throws {
        let error = await #expect(throws: SiteBuildError.self) {
            _ = try await StaticBuilder(site: fixedFileSite([.at(path, .testAdsTxt)]), outputDirectory: scratch()).build()
        }
        #expect(error?.problems == [message])
    }
}
