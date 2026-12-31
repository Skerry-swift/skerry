import Elementary
import Foundation
@testable import Skerry
import Testing

private let card = Style("card") {
    Padding(.rem(1))
    CornerRadius(8)
    Foreground(.hex("#111"))
    RawCSS("color: red")
    RawCSS("& img { inline-size: 100% }")
}

struct StylesTests {
    struct StyledPage: PrerenderedPage {
        var meta: PageMeta<TestRoute> { PageMeta(title: "Home", description: "d") }
        var content: some HTML { div { "a" }.style(card) }
        static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
        static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Self { Self() }
    }

    private func page(_ site: Site<TestRoute>) async throws -> RenderedPage {
        guard case .page(let page) = try await SiteRenderer(site: site).render(.home) else { throw SiteBuildError(["not a page"]) }
        return page
    }

    @Test func aStyleBecomesAClassInItsOwnLayer() async throws {
        let page = try await page(makeTestSite(pages: [StyledPage.self]))
        #expect(page.html.contains(#"<div class="card">a</div>"#))
        #expect(!page.html.contains("style="))
        let css = try #require(page.layoutStylesheet).css
        #expect(css.contains("@layer skerry.styles {\n  .card{padding:1rem;\nborder-radius:8px;\ncolor:#111;\ncolor: red;\n& img { inline-size: 100% }}"))
    }

    @Test func rawCSSMayNotLeaveItsRule() {
        #expect(RawCSS.isBalanced(#"content: "}"; /* } */ & a { b: c }"#))
        #expect(!RawCSS.isBalanced("} body { display: none"))
        #expect(!RawCSS.isBalanced("a { b: c"))
        #expect(!RawCSS.isBalanced("/* open"))
        #expect(!RawCSS.isBalanced(#"content: "open"#))
        #expect(!RawCSS.isBalanced(#"a: b\"#))
    }

    @Test func aToolFailureStopsThePage() async throws {
        var site = makeTestSite(pages: [StyledPage.self])
        site.stylesheets = []
        try site.processStylesheets(with: LightningCSS(targets: "chrome >= 3", executable: URL(filePath: "/usr/bin/false")))
        let page = try await page(site)
        #expect(page.layoutStylesheet == nil)
        #expect(page.contentModelProblems.contains { $0.contains("the generated stylesheet") })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKERRY_TEST_LIGHTNINGCSS"] != nil))
    func theRealToolProcessesRawCSS() async throws {
        var site = makeTestSite(pages: [StyledPage.self])
        site.stylesheets = []
        let tool = URL(filePath: ProcessInfo.processInfo.environment["SKERRY_TEST_LIGHTNINGCSS"]!)
        try site.processStylesheets(with: LightningCSS(targets: "chrome >= 100", executable: tool))
        let css = try #require(try await page(site).layoutStylesheet).css
        #expect(css.contains(".card img{inline-size:100%}"), "\(css)")
    }
}
