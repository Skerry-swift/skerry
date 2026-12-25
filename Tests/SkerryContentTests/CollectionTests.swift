#if Content
import Foundation
import Skerry
@testable import SkerryContent
import SkerryTesting
import Testing

struct Post: Decodable, Sendable {
    enum Status: String, Decodable, CaseIterable { case draft, live }
    struct Source: Decodable { let name: String; let link: URL? }

    let title: String
    let date: Date
    var tags: [String]?
    var views: Int?
    var pinned: Bool?
    var status: Status?
    var source: Source?
    var labels: [String: String]?
}

/// A `Content/` folder with these files, removed again afterwards.
func withContent<T>(_ files: [String: String], _ body: (URL) async throws -> T) async throws -> T {
    let folder = FileManager.default.temporaryDirectory.appending(path: "skerry-content-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (path, text) in files {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    return try await body(folder)
}

func collection(_ pattern: String, in folder: URL) -> SkerryContent.Collection<Post> {
    .init(loader: ContentLoader { () throws(SiteBuildError) in try ContentLoader.matches(pattern, in: folder, displayedAs: "Content") })
}

/// The problems a single post reports.
func problems(_ text: String) async throws -> [String] {
    try await withContent(["posts/a.md": text]) { folder in
        do {
            _ = try await collection("posts/*.md", in: folder).entries()
            return []
        } catch let error as SiteBuildError { return error.problems }
    }
}

let valid = "---\ntitle: Hello\ndate: 2026-10-14\n---\n"

@Suite("Collections")
struct CollectionTests {
    @Test func entriesHaveTypedFrontmatterAndIDs() async throws {
        try await withContent([
            "posts/b.md": "---\ntitle: \"B: the second\"\ndate: 2026-10-14T09:30:00Z\ntags: [x, y]\nviews: 3\npinned: true\nstatus: live\nsource:\n  name: Ada\n  link: https://example.com\nlabels:\n  any: thing\n---\nText",
            "posts/a.md": "\u{FEFF}---\r\ntitle: A\r\ndate: 2026-10-14\r\ntags:\r\n---\r\nText\r\n",
            "posts/deep/c.md": valid, "posts/.hidden.md": "no", "posts/notes.txt": "no",
        ]) { folder in
            let posts = collection("posts/*.md", in: folder)
            let entries = try await posts.entries()
            #expect(entries.map(\.id) == ["a", "b"])
            #expect(entries[0].title == "A" && entries[0].tags == nil)
            let b = try await posts.entry("b")
            #expect(b.title == "B: the second" && b.tags == ["x", "y"] && b.views == 3 && b.pinned == true && b.status == .live)
            #expect(b.source?.link?.host() == "example.com" && b.labels == ["any": "thing"])
            #expect(b.date.timeIntervalSince(entries[0].date) == 9.5 * 3600)
            await #expect(throws: PageError.self) { try await posts.entry("zzz") }
            #expect(try await collection("posts/**/*.md", in: folder).entries().map(\.id) == ["a", "b", "deep/c"])
        }
    }

    @Test(arguments: [
        ("---\ntitle: A\n---\n", "Content/posts/a.md:2:1: error: `date` is missing, and Post needs it"),
        ("---\ntitle: A\ndaet: 2026-10-14\n---\n", "Content/posts/a.md:2:1: error: `date` is missing, and Post needs it; is `daet` a misspelling of it?"),
        ("---\ntitle: A\ndate: tomorrow\n---\n", "Content/posts/a.md:3:7: error: `date` is \"tomorrow\", but it must be a date like 2026-10-14, or a time like 2026-10-14T09:30:00Z"),
        ("---\ntitle: A\ndate: 2026-02-30\n---\n", "Content/posts/a.md:3:7: error: `date` is \"2026-02-30\", but it must be a date like 2026-10-14, or a time like 2026-10-14T09:30:00Z"),
        ("---\ntitle: A\ndate: 2026-10-14\ntag: [x]\n---\n", "Content/posts/a.md:4:1: error: Post has no `tag`; did you mean `tags`?"),
        ("---\ntitle: A\ndate: 2026-10-14\ntags: x\n---\n", "Content/posts/a.md:4:7: error: `tags` is \"x\", but it must be a list, like [x]"),
        ("---\ntitle: A\ndate: 2026-10-14\nviews: many\n---\n", "Content/posts/a.md:4:8: error: `views` is \"many\", but it must be a whole number"),
        ("---\ntitle: A\ndate: 2026-10-14\nstatus: gone\n---\n", "Content/posts/a.md:4:9: error: `status` is \"gone\", but it must be one of draft, live"),
        ("---\ntitle: A\ndate: 2026-10-14\nsource:\n  link: https://a.b\n---\n", "Content/posts/a.md:5:3: error: `source.name` is missing, and Post needs it"),
        ("---\ntitle: A: B\ndate: 2026-10-14\n---\n", "Content/posts/a.md:2:"),
        ("---\ntitle: A\ntitle: B\ndate: 2026-10-14\n---\n", "Content/posts/a.md:"),
        ("---\ntitle: A\n", "Content/posts/a.md:1: error: the frontmatter has no closing --- line"),
        ("Just text", "Content/posts/a.md:2: error: `title` is missing, and Post needs it"),
    ])
    func aFrontmatterMistakeNamesItsLine(text: String, message: String) async throws {
        let found = try await problems(text)
        #expect(found.count == 1 && found[0].hasPrefix(message), "\(found)")
    }

    @Test func everyMistakeIsReportedAtOnce() async throws {
        try await withContent(["posts/a.md": "---\ntitle: A\n---\n<b>x</b>", "posts/b.md": "---\n---\n"]) { folder in
            let error = await #expect(throws: SiteBuildError.self) { try await collection("posts/*.md", in: folder).entries() }
            #expect(error?.problems.count == 3, "\(error?.problems ?? [])")
        }
    }

    @Test func aWrongPatternOrFolderIsAnError() async throws {
        try await withContent(["posts/a.md": valid]) { folder in
            for pattern in ["posts/a.md", "p*/*.md", "../*.md", "missing/*.md"] {
                await #expect(throws: SiteBuildError.self, "\(pattern)") { try await collection(pattern, in: folder).entries() }
            }
        }
    }
}

// A site with one page that shows `Shown.markdown`.
enum ContentRoute: Routable {
    case home, other
    var location: RouteLocation { self == .home ? [] : ["other"] }
    init?(location: RouteLocation) {
        if location.matches() { self = .home } else if location.matches("other") { self = .other } else { return nil }
    }
}

struct NoChrome: SiteLayout {
    var pageHeader: some HTML { EmptyHTML() }
    var pageFooter: some HTML { EmptyHTML() }
}

struct Shown: PrerenderedPage {
    @TaskLocal static var markdown: Markdown?
    var meta: PageMeta<ContentRoute> { PageMeta(title: "Shown", description: "d") }
    var content: some HTML {
        Heading("Shown")
        if let markdown = Self.markdown { markdown }
    }
    static func routes(in site: Site<ContentRoute>) -> [ContentRoute] { [.home, .other] }
    static func load(_ route: ContentRoute, in context: PrerenderContext<ContentRoute>) -> Shown { Shown() }
}

struct Gone: PageContent {
    var meta: PageMeta<ContentRoute> { .status(title: "Not found", description: "Nothing here") }
    var content: some HTML { Heading("Not found") }
}

func shownSite() -> Site<ContentRoute> {
    Site(name: "Test", url: "https://test.example/", publisher: .organization(name: "Org", logo: "/logo.png"),
         pages: [Shown.self], page: { _ in Shown.self }, layout: NoChrome(), notFound: Gone())
}

func html(_ source: String, in site: Site<ContentRoute> = shownSite()) async throws -> String {
    let markdown = try Markdown(source)
    return try await Shown.$markdown.withValue(markdown) { try await render(.home, in: site) }
}

func pageProblems(_ source: String) async throws -> [String] {
    let markdown = try Markdown(source)
    return await Shown.$markdown.withValue(markdown) {
        do { try await checkEveryRoute(shownSite()); return [] } catch { return (error as? SiteBuildError)?.problems ?? ["\(error)"] }
    }
}

@Suite("Markdown")
struct MarkdownTests {
    @Test func headingsFollowThePageAndNeverSkip() async throws {
        let source = "# Top\n\n### Deep *one*\n\n# Top\n"
        let page = try await html(source)
        #expect(page.contains("<h2 id=\"top\">Top</h2>") && page.contains("<h3 id=\"deep-one\">Deep <em>one</em></h3>") && page.contains("<h2 id=\"top-2\">Top</h2>"), "\(page)")
        #expect(try Markdown(source).headings.map(\.depth) == [1, 2, 1])
        #expect(try Markdown("## What's new?").headings.map(\.id) == ["whats-new"])
    }

    @Test func blocksRender() async throws {
        let page = try await html("""
        A & B ~~old~~ **bold** `a<b` https://example.com/a?b=1&c=2

        - one
        - [x] two

        3. three

        ```swift
        let a = "<b>"
        ```

        | L | R |
        |---|--:|
        | 1 | 2 |

        > said

        <!-- a note -->
        """)
        for part in [
            "A &amp; B <del>old</del> <strong>bold</strong> <code>a&lt;b</code>", "href=\"https://example.com/a?b=1&amp;c=2\"",
            "<li>one</li>", "<input type=\"checkbox\" disabled checked aria-label=\"Done\"> two</li>", "<ol start=\"3\"><li>three</li></ol>",
            "<pre tabindex=\"0\"><code class=\"language-swift\"><span class=\"tok-keyword\">let</span> a = <span class=\"tok-string\">&quot;&lt;b&gt;&quot;</span>\n</code></pre>",
            "<th scope=\"col\">L</th><th scope=\"col\" class=\"sk-text-right\">R</th></tr></thead><tbody><tr><td>1</td><td class=\"sk-text-right\">2</td></tr></tbody></table>",
            "<blockquote><p>said</p>",
        ] { #expect(page.contains(part), "\(part)\nin\n\(page)") }
        #expect(!page.contains("a note"))
    }

    @Test(arguments: ["<script>alert(1)</script>", "a <b onclick=x>b</b>", "a</b>", "[x](javascript:alert(1))", "[x](JavaScript:alert(1))", "[x](//evil.example)", "[x](data:text/html,a)", "[x](other)", "![](a.png)", "[x](#nowhere)"])
    func unsafeOrBrokenMarkdownIsAnError(source: String) {
        #expect(throws: SiteBuildError.self) { try Markdown(source) }
    }

    @Test func quotesCannotLeaveAnAttribute() async throws {
        let page = try await html("[x](https://a.b/\"onx=1 'a\" b')\n\n[y](/other/ 'a\" b')\n\n```a\"b\n```")
        #expect(!page.contains("\"onx") && page.contains("title=\"a&quot; b\"") && page.contains("language-a&quot;b"), "\(page)")
    }

    @Test func linksToTheSiteAreChecked() async throws {
        #expect(try await html("[x](/other)").contains("<a href=\"/other/\">x</a>"))
        #expect(try await pageProblems("## Part\n\n[x](/other/#part) [y](#part)") == [])
        #expect(try await pageProblems("text\n\n[x](/nope/)").contains { $0.contains("line 3 links to /nope/, which is not a page or a file of this site") })
        #expect(try await pageProblems("[x](/other/#gone)").contains { $0.contains("no heading with id gone") })
    }

    @Test func imagesComeFromTheSite() async throws {
        #expect(try await pageProblems("![A cat](cat.png)").contains { $0.contains("cat.png") && $0.contains("site.markdownImage") })
        var site = shownSite()
        site.markdownImage = { image in image.source == "cat.png" ? span { image.alt } : nil }
        #expect(try await html("![A cat](cat.png)", in: site).contains("<p><span>A cat</span></p>"))
    }

    @Test func deepNestingIsHandled() throws {
        let error = #expect(throws: SiteBuildError.self) { try Markdown(String(repeating: "> ", count: 20_000) + "x") }
        #expect(error?.problems.count == 1)
        _ = try Markdown("# " + String(repeating: "[", count: 5_000))
        _ = try Markdown(String(repeating: "*a ", count: 5_000))
    }
}
#endif
