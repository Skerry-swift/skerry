import Foundation
@testable import Skerry
import SkerryTesting
import Testing

private let movie = PublicAsset(source: "Tour Movie.mp4", contents: Data("0123456789".utf8))
private let poster = PublicAsset(source: "shots/tour.jpg", contents: Data("poster".utf8))
private let words = PublicAsset(source: "tour.vtt", contents: Data("WEBVTT".utf8))
private let logo = PublicAsset(source: "logo.svg", contents: Data("<svg/>".utf8))
private let hidden = PublicAsset(source: "hidden.png", contents: Data("hidden".utf8))

private struct MediaPage: PrerenderedPage {
    var meta: PageMeta<TestRoute> { PageMeta(title: "Media", description: "Images and video") }
    var content: some HTML {
        Heading("Media")
        Img(logo, alt: "Logo", width: 1, height: 1)
        Img(hidden, alt: "Not listed", width: 1, height: 1, indexable: false)
        Img(decorative: words, width: 1, height: 1)
        Video(
            movie, title: "A tour", description: "Adding <one> note.", thumbnail: poster, uploaded: Date(timeIntervalSince1970: 0),
            captions: .tracks(Video.Track(words, language: "en", label: "English")), width: 640, height: 360, duration: 95
        )
    }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> MediaPage { MediaPage() }
}

@Suite("Indexable media")
struct MediaTests {
    @Test func addressesArePermanent() {
        #expect(PermanentFile.path(for: "Photos/My Cat.JPG") == "/media/photos/my-cat.jpg")
        #expect(PermanentFile.path(for: "posts/Photo One.png", extension: "jpg") == "/media/posts/photo-one.jpg")
        #expect(!PermanentFile.conflicts([PermanentFile(path: "/media/a", identity: "1"), PermanentFile(path: "/media/a", identity: "2")]).isEmpty)
    }

    @Test func theBuildServesListsAndDescribesThem() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "media-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        _ = try await StaticBuilder(site: makeTestSite(pages: [MediaPage.self]), outputDirectory: out).build()
        let html = try String(contentsOf: out.appending(path: "index.html"), encoding: .utf8)
        #expect(html.contains(#"<img src="/media/logo.svg""#) && html.contains(#"<img src="/_skerry/hidden."#))
        #expect(html.contains(#"<source src="/media/tour-movie.mp4" type="video/mp4">"#))
        #expect(html.contains(#"poster="/media/shots/tour.jpg""#))
        #expect(html.contains(#"kind="captions""#) && html.contains(#"srclang="en" label="English" default"#))
        #expect(html.contains(#""@type":"VideoObject""#) && html.contains(#""duration":"PT95S""#))
        for file in ["media/logo.svg", "media/tour-movie.mp4", "media/shots/tour.jpg"] {
            #expect(FileManager.default.fileExists(atPath: out.appending(path: file).path), "\(file)")
        }
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "media/hidden.png").path))
        let sitemap = try String(contentsOf: out.appending(path: "sitemap.xml"), encoding: .utf8)
        #expect(sitemap.contains("xmlns:video=") && sitemap.contains("xmlns:image="))
        #expect(sitemap.contains("<image:loc>https://test.example/media/logo.svg</image:loc>"))
        #expect(!sitemap.contains("hidden") && !sitemap.contains("tour.vtt"))
        #expect(sitemap.contains("<video:content_loc>https://test.example/media/tour-movie.mp4</video:content_loc>"))
        #expect(sitemap.contains("<video:description>Adding &lt;one&gt; note.</video:description>"))
    }

    /// Safari asks for parts of a video.
    @Test func theServerAnswersARange() async throws {
        let site = makeTestSite(pages: [MediaPage.self])
        _ = try await SiteRenderer(site: site).render(.home)
        let server = try SiteServer(site: site)
        let part = await server.respond(method: "GET", path: "/media/tour-movie.mp4", headers: ["range": "bytes=2-5"])
        #expect(part.status == 206 && String(decoding: part.body, as: UTF8.self) == "2345")
        #expect(part.header("Content-Range") == "bytes 2-5/10")
        let beyond = await server.respond(method: "GET", path: "/media/tour-movie.mp4", headers: ["range": "bytes=20-"])
        #expect(beyond.status == 416)
    }
}
