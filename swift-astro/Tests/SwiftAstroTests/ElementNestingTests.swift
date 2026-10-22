import Foundation
import Testing
@testable import SwiftAstro

/// Every exported element and component nests inside `li`, `p` and the sectioning
/// elements. `li` needs `Sendable` content, so this file only compiles while every type
/// stays `Sendable` (the landing page's friction report, item 3: `li { ExternalLink(…) }`
/// did not compile). Each property below is one container holding every type.
@Suite("Element nesting")
struct ElementNestingTests {
    struct EveryElementPage: PageContent {
        var meta: PageMeta<TestRoute> { PageMeta(title: "Nesting", description: "d") }

        var content: some HTML {
            Heading("Nesting")
            inListItems
            inParagraphs
            Section { Heading("In a section"); typed; layout }
            Article { Heading("In an article"); typed; layout }
            Aside { Heading("In an aside"); typed; layout }
            Nav(label: "In a nav") { typed; layout }
        }

        /// The framework's own elements and components.
        @HTMLBuilder var typed: some HTML & Sendable {
            Link(to: TestRoute.home) { "Home" }
            ExternalLink("https://example.com") { "Example" }
            Heading("Heading")
            Time(Date(timeIntervalSince1970: 0))
            Img(src: "/a.png", alt: "A", width: 1, height: 1)
            Field("Name", name: "name")
            GetForm(to: TestRoute.home) { SubmitButton("Go") }
            Breadcrumbs()
            RawHTML(unsafe: "<b>raw</b>")
            ul { li("One") }
            ol { li("Two") }
        }

        /// The layout primitives and modifiers.
        @HTMLBuilder var layout: some HTML & Sendable {
            Stack(.horizontal, spacing: 4) { span { "a" } }
            Stack { span { "b" } }.collapse(below: .px(320))
            Spacer()
            Grid(columns: .adaptive(minimum: .px(100))) { span { "c" } }
            Overlay { span { "d" } }
            ScrollView(.horizontal) { span { "e" } }
            span { "f" }.padding().frame(maxWidth: .fill).safeAreaPadding()
            ExternalLink("https://example.com") { "Padded" }.padding(.horizontal, 4)
        }

        @HTMLBuilder var inListItems: some HTML {
            ul {
                li { Link(to: TestRoute.home) { "Home" } }
                li { ExternalLink("https://example.com") { "GitHub" } }
                li { ExternalLink("https://example.com") { "Styled" }.attributes(.class("button")) }
                li { Heading("Heading") }
                li { Section { Heading("Section") } }
                li { Article { Heading("Article") } }
                li { Aside { Heading("Aside") } }
                li { Nav(label: "Nested") { ul { li("Deep") } } }
                li { Time(Date(timeIntervalSince1970: 0)) }
                li { Img(src: "/a.png", alt: "A", width: 1, height: 1) }
                li { Field("Email", name: "email", kind: .email) }
                li { GetForm(to: TestRoute.home) { SubmitButton("Go") } }
                li { SubmitButton("Submit") }
                li { Breadcrumbs() }
                li { RawHTML(unsafe: "<b>raw</b>") }
                li { ol { li("Nested") } }
                li { typed }
                li { layout }
            }
        }

        @HTMLBuilder var inParagraphs: some HTML {
            p { Link(to: TestRoute.home) { "Home" } }
            p { ExternalLink("https://example.com") { "GitHub" } }
            p { Time(Date(timeIntervalSince1970: 0)) }
            p { Img(src: "/a.png", alt: "A", width: 1, height: 1) }
            p { Field("Search", name: "q", kind: .search) }
            p { SubmitButton("Go") }
            p { RawHTML(unsafe: "<b>raw</b>") }
            p { Spacer() }
            p { span { "padded" }.padding(.leading, 4) }
        }
    }

    @Test func everyElementNestsAndRenders() async throws {
        let page = try await SiteRenderer(site: makeTestSite()).render(content: EveryElementPage(), at: .home)
        #expect(page.contentModelProblems.isEmpty, "\(page.contentModelProblems)")
        #expect(page.html.contains(#"<li><a href="https://example.com">GitHub</a></li>"#))
        #expect(page.html.contains(#"<li><a href="https://example.com" class="button">Styled</a></li>"#))
        #expect(page.html.contains(#"<p><a href="https://example.com">GitHub</a></p>"#))
    }

    @Test func wrappersAreSendableWhenTheirContentIs() {
        func requireSendable<T: Sendable>(_: T.Type) {}
        requireSendable(ExternalLink<EmptyHTML>.self)
        requireSendable(Link<TestRoute, EmptyHTML>.self)
        requireSendable(Heading<EmptyHTML>.self)
        requireSendable(Section<EmptyHTML>.self)
        requireSendable(Article<EmptyHTML>.self)
        requireSendable(Aside<EmptyHTML>.self)
        requireSendable(Nav<EmptyHTML>.self)
        requireSendable(GetForm<TestRoute, EmptyHTML>.self)
        requireSendable(ul<EmptyHTML>.self)
        requireSendable(ol<EmptyHTML>.self)
        requireSendable(li<EmptyHTML>.self)
        requireSendable(Stack<EmptyHTML>.self)
        requireSendable(CollapsingStack<EmptyHTML>.self)
        requireSendable(Grid<EmptyHTML>.self)
        requireSendable(Overlay<EmptyHTML>.self)
        requireSendable(ScrollView<EmptyHTML>.self)
        requireSendable(LayoutModified<Stack<EmptyHTML>>.self)
        requireSendable(Spacer.self)
        requireSendable(Time.self)
        requireSendable(Img.self)
        requireSendable(Field.self)
        requireSendable(SubmitButton.self)
        requireSendable(Breadcrumbs.self)
        requireSendable(RawHTML.self)
    }
}
