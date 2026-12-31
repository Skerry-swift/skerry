#if canImport(CryptoKit)
import CryptoKit
#endif
import Foundation
import Testing
@testable import Skerry
import SkerryTesting

/// Layout primitives and the inline-style check, from the landing page's friction report
/// (item 4) and DESIGN.md, Layout primitives.
@Suite("Layout primitives")
struct LayoutTests {
    struct LayoutPage: PrerenderedPage {
        var meta: PageMeta<TestRoute> { PageMeta(title: "Home", description: "d") }
        var content: some HTML {
            Stack(.horizontal, alignment: .center, spacing: 12) {
                p { "Logo" }
                Spacer()
                p { "Menu" }
            }
            .collapse(below: .px(480))
            Grid(columns: .adaptive(minimum: .px(240)), spacing: .rem(1.5)) {
                Article { Heading("One") }
                Article { Heading("Two") }
            }
            Overlay(alignment: .bottomLeading) {
                p { "Background" }
                p { "Caption" }
            }
            ScrollView(.horizontal, spacing: 16, snap: .start, label: "Gallery") {
                p { "A" }
                p { "B" }
            }
            p { "Wide" }.padding(.horizontal, 24).frame(maxWidth: .fill)
            div { "Column" }.frame(maxWidth: .px(960)).padding()
            footer { "Notch" }.safeAreaPadding(.bottom)
            p { "Start" }.padding(.leading, 8)
        }
        static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
        static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Self { Self() }
    }

    func rendered() async throws -> RenderedPage {
        try await SiteRenderer(site: makeTestSite(pages: [LayoutPage.self])).render(content: LayoutPage(), at: .home)
    }

    @Test func primitivesRenderClassesNeverStyles() async throws {
        let page = try await rendered()
        #expect(page.contentModelProblems.isEmpty, "\(page.contentModelProblems)")
        #expect(!page.html.contains("style="))
        #expect(page.html.contains(#"<div class="sk-container"><div class="sk-hstack sk-gap-12px sk-align-center sk-collapse-480px"><p>Logo</p><div class="sk-spacer"></div><p>Menu</p></div></div>"#))
        #expect(page.html.contains(#"<div class="sk-grid sk-cols-"#))
        #expect(page.html.contains(#"<div class="sk-overlay sk-place-bottom-leading">"#))
        #expect(page.html.contains(#"<div class="sk-scroll-x sk-gap-16px sk-snap-x sk-snap-start" role="region" aria-label="Gallery" tabindex="0">"#))
        #expect(page.html.contains(#"<p class="sk-pe-24px sk-ps-24px sk-fill-width">Wide</p>"#)
            || page.html.contains(#"<p class="sk-ps-24px sk-pe-24px sk-fill-width">Wide</p>"#))
        #expect(page.html.contains(#"<div class="sk-maxw-960px sk-p-1rem">Column</div>"#))
        #expect(page.html.contains(#"<p class="sk-ps-8px">Start</p>"#))
        // Headings inside the grid's articles still take their level from nesting.
        #expect(page.html.contains("<h1>One</h1>") || page.html.contains("<h2>One</h2>"))
    }

    @Test func rulesGoIntoALinkedHashedStylesheet() async throws {
        let page = try await rendered()
        let sheet = try #require(page.layoutStylesheet)
        #expect(page.html.contains(#"<link rel="stylesheet" href="\#(sheet.href)" integrity="\#(sheet.integrity)" crossorigin="anonymous">"#))
        #expect(!page.html.contains(RenderContext.layoutStylesheetPlaceholder))
        #expect(sheet.href.hasPrefix("/_skerry/layout.") && sheet.href.hasSuffix(".css"))
        #expect(sheet.integrity == "sha256-" + SHA256.base64(Array(sheet.css.utf8)))
        #if canImport(CryptoKit)
        // Checked against an independent implementation: browsers block a stylesheet whose
        // integrity does not match.
        let digest = Data(CryptoKit.SHA256.hash(data: Data(sheet.css.utf8))).base64EncodedString()
        #expect(sheet.integrity == "sha256-" + digest)
        #endif
        let css = sheet.css
        for rule in [
            "@layer skerry.layout {",
            ".sk-hstack{display:flex;flex-direction:row}",
            ".sk-gap-12px{gap:12px}",
            ".sk-gap-1_5rem{gap:1.5rem}",
            ".sk-align-center{align-items:center}",
            ".sk-spacer{flex-grow:1}",
            ".sk-container{container-type:inline-size;inline-size:100%;box-sizing:border-box}",
            "@container (width < 480px){.sk-collapse-480px{flex-direction:column;align-items:stretch}}",
            "grid-template-columns:repeat(auto-fill, minmax(min(240px, 100%), 1fr))",
            ".sk-overlay>*{grid-area:1/1}",
            ".sk-place-bottom-leading{place-items:end start}",
            ".sk-scroll-x{display:flex;overflow-x:auto;overscroll-behavior-inline:contain}",
            ".sk-snap-x{scroll-snap-type:x mandatory}",
            ".sk-snap-start>*{scroll-snap-align:start}",
            ".sk-ps-24px{padding-inline-start:24px}",
            ".sk-pe-24px{padding-inline-end:24px}",
            ".sk-fill-width{inline-size:100%;box-sizing:border-box}",
            ".sk-hstack>.sk-fill-width{flex:1 1 0%;min-inline-size:0}",
            ".sk-maxw-960px{max-inline-size:960px;inline-size:100%;box-sizing:border-box;margin-inline:auto}",
            ".sk-p-1rem{padding:1rem}",
            ".sk-safe-bottom-0px{padding-block-end:env(safe-area-inset-bottom,0px)}",
        ] {
            #expect(css.contains(rule), "missing \(rule)")
        }
        // Container queries and edges come after the rules they override.
        let base = try #require(css.range(of: ".sk-hstack{"))
        let query = try #require(css.range(of: "@container"))
        #expect(base.lowerBound < query.lowerBound)
        #expect(try #require(css.range(of: ".sk-p-1rem")).lowerBound < (try #require(css.range(of: ".sk-ps-8px"))).lowerBound)
        // The safe area needs the page to extend under the notch.
        #expect(page.html.contains(#"content="width=device-width, initial-scale=1, viewport-fit=cover""#))
    }

    @Test func pagesWithoutPrimitivesLinkNoStylesheet() async throws {
        let page = try await SiteRenderer(site: makeTestSite()).render(content: TestHome(), at: .home)
        #expect(page.layoutStylesheet == nil)
        #expect(!page.html.contains("/_skerry/layout."))
        #expect(!page.html.contains(RenderContext.layoutStylesheetPlaceholder))
        #expect(!page.html.contains("viewport-fit"))
    }

    @Test func samePrimitivesShareOneFile() async throws {
        let a = try await rendered()
        let b = try await rendered()
        #expect(a.layoutStylesheet == b.layoutStylesheet)
    }

    @Test func theBuildWritesTheStylesheetAndCountsIt() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "skerry-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: makeTestSite(pages: [LayoutPage.self]), outputDirectory: out).build()
        let sheet = try #require(try await rendered().layoutStylesheet)
        let written = try String(contentsOf: out.appending(path: String(sheet.href.dropFirst())), encoding: .utf8)
        #expect(written == sheet.css)
        let weight = try #require(report.weights.first { $0.path == "/" })
        #expect(weight.contributors.contains { $0.kind == .css && $0.name.hasPrefix("layout.") })
    }

    @Test func theServerServesTheStylesheet() async throws {
        let server = SiteServer(site: makeTestSite(pages: [LayoutPage.self]))
        let page = await server.respond(method: "GET", path: "/")
        let html = String(decoding: page.body, as: UTF8.self)
        let sheet = try #require(try await rendered().layoutStylesheet)
        #expect(html.contains(sheet.href))
        let css = await server.respond(method: "GET", path: sheet.href)
        #expect(css.status == 200)
        #expect(String(decoding: css.body, as: UTF8.self) == sheet.css)
        #expect(css.headers.contains { $0.0 == "Content-Type" && $0.1 == "text/css; charset=utf-8" })
        #expect(css.headers.contains { $0.0 == "Cache-Control" && $0.1.contains("immutable") })
    }

    // MARK: Reflow at 320 px

    struct TooWidePage: PrerenderedPage {
        var meta: PageMeta<TestRoute> { PageMeta(title: "Home", description: "d") }
        var content: some HTML {
            Grid(columns: [.fixed(200), .fixed(200)], spacing: 16) { p { "a" } }
            div { "Fixed" }.frame(width: 400)
            Grid(columns: .adaptive(minimum: .px(400))) { p { "fits" } }
            div { "Capped" }.frame(maxWidth: .px(1200))
        }
        static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
        static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Self { Self() }
    }

    @Test func fixedWidthsOver320PixelsWarn() async throws {
        let out = FileManager.default.temporaryDirectory.appending(path: "skerry-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: makeTestSite(pages: [TooWidePage.self]), outputDirectory: out).build()
        #expect(report.warnings == [
            "/: a Grid with columns 200px 200px needs about 416 px, wider than a 320 px screen, so it scrolls sideways (WCAG 1.4.10 Reflow); use .adaptive(minimum:) or .flexible() columns",
            "/: .frame(width: 400px) is wider than a 320 px screen, so it scrolls sideways (WCAG 1.4.10 Reflow); use maxWidth instead",
        ])
    }

    // MARK: Inline styles the CSP would block

    struct InlineStylePage: PrerenderedPage {
        @TaskLocal static var variant = 0
        var meta: PageMeta<TestRoute> { PageMeta(title: "Home", description: "d") }
        var content: some HTML {
            Heading("Home")
            switch Self.variant {
            case 0: p(.style("color: red")) { "Red" }
            case 1: RawHTML(unsafe: "<div class='x' style='margin:0'>Raw</div>")
            case 2: RawHTML(unsafe: "<style>p{color:red}</style>")
            default: p { #"Writing style="color: red" or <style> in text is fine."# }
            }
        }
        static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
        static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Self { Self() }
    }

    @Test(arguments: [
        (0, #"/: <p style="color: red"> is an inline style, which the page's Content-Security-Policy (style-src 'self') blocks; move the rule to a stylesheet in Public/ or use a layout primitive (Stack, Grid, .padding(), .frame())"#),
        (1, #"/: <div style="margin:0"> is an inline style, which the page's Content-Security-Policy (style-src 'self') blocks; move the rule to a stylesheet in Public/ or use a layout primitive (Stack, Grid, .padding(), .frame())"#),
        (2, #"/: the page has 1 <style> element, which the page's Content-Security-Policy (style-src 'self') blocks; move the rules to a stylesheet in Public/"#),
        (3, nil),
    ] as [(Int, String?)])
    func inlineStylesFailTheBuild(variant: Int, expected: String?) async throws {
        try await InlineStylePage.$variant.withValue(variant) {
            let out = FileManager.default.temporaryDirectory.appending(path: "skerry-tests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: out) }
            let build = { _ = try await StaticBuilder(site: makeTestSite(pages: [InlineStylePage.self]), outputDirectory: out).build() }
            if let expected {
                let error = await #expect(throws: SiteBuildError.self) { try await build() }
                #expect(error?.problems == [expected])
            } else {
                try await build()
            }
        }
    }

    @Test(arguments: [
        #"<p onclick="x()">t</p>"#,
        #"<svg OnLoad=x()></svg>"#,
        #"<a href="javascript:x()">t</a>"#,
        "<a href=\" \u{1}Java\tScript:x()\">t</a>",
        #"<form action="javascript:x()"></form>"#,
    ])
    func inlineScriptsAreProblems(html: String) {
        let problems = MarkupCheck.problems(in: html)
        #expect(problems.count == 1 && problems[0].contains("script-src"), "\(problems)")
    }

    @Test func linksAndTextThatOnlyMentionScriptAreFine() {
        let html = #"<a href="/javascript:-guide">javascript: URLs</a><p data-onclick="x" title="onclick=">onclick="x"</p><a href="/on">on</a>"#
        #expect(MarkupCheck.problems(in: html) == [])
    }

    @Test func scannerSkipsCommentsScriptsAndQuotedValues() {
        let html = #"<!-- <p style="x"> --><script type="application/ld+json">{"a":"<b style=1>"}</script><a title="style=&quot;x&quot;" href="/">ok</a><img alt='a > b' style=width:1px>"#
        #expect(MarkupCheck.problems(in: html) == [
            #"<img style="width:1px"> is an inline style, which the page's Content-Security-Policy (style-src 'self') blocks; move the rule to a stylesheet in Public/ or use a layout primitive (Stack, Grid, .padding(), .frame())"#,
        ])
    }
}
