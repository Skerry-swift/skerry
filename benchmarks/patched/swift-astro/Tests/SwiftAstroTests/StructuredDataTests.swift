import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

@Suite("JSON-LD page kinds")
struct StructuredDataTests {
    struct KindPage: PageContent {
        let kind: PageKind<TestRoute>
        var image: SocialImage? = SocialImage(url: "/card.png", alt: "Card", width: 1200, height: 630)
        var meta: PageMeta<TestRoute> { PageMeta(title: "Kinds", description: "Every page kind", schema: kind, image: image) }
        var content: some HTML { Heading("Kinds") }
    }

    static let date = Date(timeIntervalSince1970: 1_790_000_000)
    static let person = Person(name: "Grace", url: "https://grace.example", sameAs: ["https://github.com/grace"])

    static let kinds: [(String, PageKind<TestRoute>)] = [
        ("WebPage", .website),
        ("BlogPosting", .article(headline: "Hello", published: date, author: person)),
        ("NewsArticle", .article(ArticleInfo(headline: "News", published: date, style: .newsArticle))),
        ("CollectionPage", .collection([CollectionItem(.item(id: "1"), name: "One")])),
        ("ProfilePage", .profile(person)),
        ("VideoGame", .game(GameInfo(name: "Space Swift", genre: "Puzzle", platforms: ["Web"], rating: AggregateRating(value: 4.5, count: 12)))),
        ("DiscussionForumPosting", .discussion(ForumThread(headline: "Q", author: person, published: date, text: "How?", commentCount: 3))),
        ("HowTo", .howTo(steps: [HowToStep(name: "Install", text: "Run swift build.")])),
    ]

    @Test(arguments: kinds.indices)
    func everyKindValidates(index: Int) async throws {
        let (expectedType, kind) = Self.kinds[index]
        for publisher in [Publisher.organization(name: "Org", logo: "/logo.png", sameAs: ["https://org.example"]), .person(Self.person)] {
            let site = makeTestSite(publisher: publisher)
            let html = try await SiteRenderer(site: site).render(content: KindPage(kind: kind), at: .home).html
            let report = SchemaOrgValidator.validate(html: html)
            #expect(report.errors.isEmpty, "\(expectedType): \(report)")
            #expect(report.warnings.isEmpty, "\(expectedType): \(report)")
            #expect(report.types.contains(expectedType))
            #expect(report.types.contains("WebSite"))
        }
    }

    @Test func validatorCatchesMistakes() {
        let bad = #"""
        {"@context":"http://schema.org","@graph":[
          {"@type":"BlogPosting","@id":"https://x.example/#a","headline":"h","rating":5,"datePublished":"yesterday",
           "author":{"@id":"https://x.example/#nobody"}},
          {"@type":"Blogpost","@id":"https://x.example/#b"}
        ]}
        """#
        let report = SchemaOrgValidator.validate(jsonLD: bad)
        #expect(report.errors.contains("@context must be \"https://schema.org\""))
        #expect(report.errors.contains { $0.contains("rating is not a property of BlogPosting") })
        #expect(report.errors.contains { $0.contains("datePublished must be an ISO 8601 date") })
        #expect(report.errors.contains { $0.contains("#nobody does not resolve") })
        #expect(report.errors.contains { $0.contains("unknown schema.org type Blogpost") })
    }

    @Test func statusPagesHaveNoPageNode() async throws {
        let html = try await SiteRenderer(site: makeTestSite()).renderStatusPage(TestStatus(), status: 404).html
        #expect(html.contains(#"<meta name="robots" content="noindex">"#))
        #expect(!html.contains("rel=\"canonical\""))
        let report = SchemaOrgValidator.validate(html: html)
        #expect(report.errors.isEmpty, "\(report)")
        #expect(report.types == ["WebSite", "Organization", "ImageObject"])
    }
}
