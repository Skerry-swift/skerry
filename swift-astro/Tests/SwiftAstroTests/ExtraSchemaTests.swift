import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

/// `PageMeta(extraSchema:)`, the software and FAQ nodes, title templates and custom meta
/// tags, from the landing page's friction report (item 2).
@Suite("Extra schema and head")
struct ExtraSchemaTests {
    struct SchemaPage: PageContent {
        var extra: [any SchemaNode]
        var meta: PageMeta<TestRoute> { PageMeta(title: "Project", description: "A project page", extraSchema: extra) }
        var content: some HTML { Heading("Project") }
    }

    static let project: [any SchemaNode] = [
        SoftwareSourceCode(
            name: "swift-astro", description: "A Swift web framework.",
            codeRepository: "https://github.com/example/swift-astro",
            programmingLanguage: "Swift", runtimePlatform: "Swift 6.4",
            license: "https://opensource.org/license/apache-2-0",
            targetProduct: .node("app")
        ),
        SoftwareApplication(name: "swift-astro", applicationCategory: "DeveloperApplication", operatingSystem: "macOS, Linux", offer: .free),
        FAQPage([
            Question("Do I need JavaScript?", answer: "No."),
            Question("Is it <fast>?", answer: "Yes & it is checked."),
        ]),
    ]

    @Test func softwareAndFAQNodesJoinTheOneGraph() async throws {
        let html = try await SiteRenderer(site: makeTestSite()).render(content: SchemaPage(extra: Self.project), at: .home)
        let report = SchemaOrgValidator.validate(html: html.html)
        #expect(report.errors.isEmpty, "\(report)")
        #expect(html.contentModelProblems.isEmpty)
        #expect(SchemaOrgValidator.jsonLDBlocks(in: html.html).count == 1)
        for type in ["WebSite", "WebPage", "SoftwareSourceCode", "SoftwareApplication", "Offer", "FAQPage", "Question", "Answer"] {
            #expect(report.types.contains(type), "\(type) missing")
        }
        // No rating: valid markup, but Google's rich result would need one.
        #expect(report.warnings == ["@graph (SoftwareApplication): Google needs aggregateRating or review for a software app rich result"])
        let block = SchemaOrgValidator.jsonLDBlocks(in: html.html)[0]
        #expect(block.contains(#""@type":"SoftwareSourceCode","@id":"https://test.example/#software""#))
        #expect(block.contains(#""targetProduct":{"@id":"https://test.example/#app"}"#))
        #expect(block.contains(#""publisher":{"@id":"https://test.example/#publisher"}"#))
        // Text from content is escaped inside the script, as for the framework's own nodes.
        #expect(block.contains(#"Is it \u003cfast\u003e?"#))
        #expect(block.contains(#"Yes \u0026 it is checked."#))
    }

    @Test func extraNodesOnStatusPagesUseTheHomeURL() async throws {
        struct Status: PageContent {
            var meta: PageMeta<TestRoute> {
                var meta = PageMeta<TestRoute>.status(title: "Gone", description: "d")
                meta.extraSchema = [FAQPage([Question("Where did it go?", answer: "Away.")])]
                return meta
            }
            var content: some HTML { Heading("Gone") }
        }
        let page = try await SiteRenderer(site: makeTestSite()).renderStatusPage(Status(), status: 404)
        #expect(SchemaOrgValidator.validate(html: page.html).errors.isEmpty)
        #expect(page.html.contains(#""@id":"https://test.example/#faq""#))
    }

    @Test func aClashingIDOrDanglingReferenceIsAProblem() async throws {
        let clash = SoftwareApplication(id: "webpage", name: "Clash")
        let dangling = SoftwareSourceCode(name: "Code", codeRepository: "https://example.com/code", targetProduct: .node("nothing"))
        let page = try await SiteRenderer(site: makeTestSite()).render(content: SchemaPage(extra: [clash, dangling]), at: .home)
        #expect(page.contentModelProblems.contains("two JSON-LD nodes have the @id https://test.example/#webpage; give the PageMeta(extraSchema:) node another id"))
        #expect(page.contentModelProblems.contains("a JSON-LD reference to https://test.example/#nothing does not resolve; no node on the page has that @id"))
    }

    // MARK: The build and the validator agree

    struct SecondBlockPage: PrerenderedPage {
        var meta: PageMeta<TestRoute> { PageMeta(title: "Home", description: "d") }
        var content: some HTML {
            Heading("Home")
            RawHTML(unsafe: #"<script type="application/ld+json">{"@context":"https://schema.org","@graph":[]}</script>"#)
        }
        static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
        static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Self { Self() }
    }

    @Test func aSecondJSONLDBlockFailsTheBuildLikeTheValidator() async throws {
        let site = makeTestSite(pages: [SecondBlockPage.self])
        let message = "/: the page has 2 JSON-LD blocks, but a page has one @graph; add the extra nodes with PageMeta(extraSchema:) instead of another <script type=\"application/ld+json\">"

        let out = FileManager.default.temporaryDirectory.appending(path: "swift-astro-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let error = await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: site, outputDirectory: out).build()
        }
        #expect(error?.problems == [message])

        let checkError = await #expect(throws: SiteBuildError.self) { try await checkEveryRoute(site) }
        #expect(checkError?.problems == [message])

        let html = try await SwiftAstroTesting.render(TestRoute.home, in: site)
        #expect(SchemaOrgValidator.validate(html: html).errors == ["expected exactly one JSON-LD block, found 2"])
    }

    // MARK: Validator coverage for the new types

    @Test func validatorChecksFAQAndOffers() {
        let bad = #"""
        {"@context":"https://schema.org","@graph":[
          {"@type":"FAQPage","@id":"https://x.example/#faq","url":"https://x.example/",
           "mainEntity":[{"@type":"Question","name":"Q"},{"@type":"Answer","text":"A"}]},
          {"@type":"SoftwareApplication","@id":"https://x.example/#app","name":"App","offers":{"@type":"Offer","priceCurrency":"USD"}},
          {"@type":"SoftwareSourceCode","@id":"https://x.example/#code","name":"Code","codeRepository":"github.com/x"}
        ]}
        """#
        let report = SchemaOrgValidator.validate(jsonLD: bad)
        #expect(report.errors.contains { $0.contains("every FAQPage mainEntity must be a Question") })
        #expect(report.errors.contains { $0.contains("(Question): Google requires acceptedAnswer") })
        #expect(report.errors.contains { $0.contains("(Offer): Google requires price") })
        #expect(report.errors.contains { $0.contains("codeRepository must be an absolute URL") })
        #expect(report.warnings.contains { $0.contains("Google needs offers with a price") })
    }

    // MARK: Titles and meta tags

    struct TitlePage: PageContent {
        var title: String
        var exact = false
        var tags: [HeadMeta] = []
        var meta: PageMeta<TestRoute> {
            var meta = PageMeta<TestRoute>(title: title, description: "d")
            if exact { meta = meta.exactTitle() }
            meta.headMeta = tags
            return meta
        }
        var content: some HTML { Heading(title) }
    }

    func title(_ page: TitlePage, template: String? = nil, siteMeta: [HeadMeta] = []) async throws -> RenderedPage {
        var site = makeTestSite()
        if let template { site.titleTemplate = template }
        site.meta = siteMeta
        return try await SiteRenderer(site: site).render(content: page, at: .home)
    }

    @Test func titlesFollowTheSiteTemplate() async throws {
        #expect(try await title(TitlePage(title: "Docs")).html.contains("<title>Docs · Test Site</title>"))
        #expect(try await title(TitlePage(title: "Test Site")).html.contains("<title>Test Site</title>"))
        #expect(try await title(TitlePage(title: "Docs"), template: "%s | Test").html.contains("<title>Docs | Test</title>"))
        let exact = try await title(TitlePage(title: "Websites the compiler checks", exact: true))
        #expect(exact.html.contains("<title>Websites the compiler checks</title>"))
        // Open Graph keeps the bare title either way.
        #expect(exact.html.contains(#"<meta property="og:title" content="Websites the compiler checks">"#))
        let site = Site<TestRoute>(name: "S", url: "https://s.example", publisher: .organization(name: "S"), pages: [], page: { _ in TestHome.self },
                                   layout: TestLayout(), notFound: TestStatus(), titleTemplate: "%s — S")
        #expect(site.titleTemplate == "%s — S")
    }

    @Test func customMetaTagsWithoutRawHTML() async throws {
        let page = try await title(
            TitlePage(title: "Home", tags: [.themeColor("#111111", media: "(prefers-color-scheme: dark)"), .property("og:video", content: "https://v.example/a.mp4")]),
            siteMeta: [.themeColor("#ffffff", media: "(prefers-color-scheme: dark)"), .themeColor("#f05138"), .name("color-scheme", content: "light dark")]
        )
        #expect(page.contentModelProblems.isEmpty)
        #expect(page.html.contains(##"<meta name="theme-color" content="#f05138">"##))
        #expect(page.html.contains(#"<meta name="color-scheme" content="light dark">"#))
        // The page's dark theme color replaces the site's.
        #expect(page.html.contains(##"<meta name="theme-color" content="#111111" media="(prefers-color-scheme: dark)">"##))
        #expect(!page.html.contains("#ffffff"))
        #expect(page.html.contains(#"<meta property="og:video" content="https://v.example/a.mp4">"#))
    }

    @Test func tagsTheFrameworkOwnsAreRefused() async throws {
        let page = try await title(TitlePage(title: "Home", tags: [.name("description", content: "x"), .name("viewport", content: "user-scalable=no"), .property("og:title", content: "x")]))
        #expect(page.contentModelProblems == [
            #"<meta name="description"> cannot be set with HeadMeta; use PageMeta(description:)"#,
            #"<meta name="viewport"> cannot be set with HeadMeta; the framework writes the viewport; PageMeta cannot disable zooming"#,
            #"<meta property="og:title"> cannot be set with HeadMeta; the framework writes og:title from PageMeta and Site"#,
        ])
        #expect(!page.html.contains("user-scalable"))
    }
}
