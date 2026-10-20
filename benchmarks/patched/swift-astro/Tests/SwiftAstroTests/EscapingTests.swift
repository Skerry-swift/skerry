import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

@Suite("Escaping by default")
struct EscapingTests {
    let hostile = #"</script><script>alert("x")</script> & 'q'"#

    @Test func textIsEscaped() {
        let html = p { hostile }.render()
        #expect(html == #"<p>&lt;/script&gt;&lt;script&gt;alert("x")&lt;/script&gt; &amp; 'q'</p>"#)
    }

    @Test func attributesAreEscaped() {
        let html = div(.class(hostile)) { "x" }.render()
        #expect(html.contains(#"class="</script><script>alert(&quot;x&quot;)</script> &amp; 'q'""#))
        #expect(!html.contains(#"alert("x")"#))
    }

    @Test func rawHTMLIsTheOnlyWayOut() {
        #expect(RawHTML(unsafe: "<b>bold</b>").render() == "<b>bold</b>")
        #expect(div { "<b>bold</b>" }.render() == "<div>&lt;b&gt;bold&lt;/b&gt;</div>")
    }

    @Test func jsonEscapesScriptBreakouts() {
        let json = JSON.object([("name", .string("</script><!-- & \u{2028}"))]).serialized()
        #expect(json == #"{"name":"\u003c/script\u003e\u003c!-- \u0026 \u2028"}"#)
        #expect(!json.contains("<"))
    }

    @Test func headAndJSONLDAreEscaped() async throws {
        struct Hostile: PrerenderedPage {
            let text: String
            var meta: PageMeta<TestRoute> {
                PageMeta(title: text, description: text, schema: .article(headline: text, published: Date(timeIntervalSince1970: 0)))
            }
            var content: some HTML { Heading(text) }
            static func routes(in site: Site<TestRoute>) -> [TestRoute] { [] }
            static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> Hostile { Hostile(text: "") }
        }
        let html = try await render(Hostile(text: hostile), at: .home, in: makeTestSite())
        // Attribute values may contain "</script>" (inert inside quotes); the only script
        // element is the JSON-LD block, and its body has no "<" at all.
        #expect(html.components(separatedBy: "<script ").count == 2)
        #expect(!SchemaOrgValidator.jsonLDBlocks(in: html)[0].contains("<"))
        #expect(html.contains(#"<meta property="og:title" content="</script><script>alert(&quot;x&quot;)</script> &amp; 'q'">"#))
        #expect(html.contains("<title>&lt;/script&gt;&lt;script&gt;alert(\"x\")&lt;/script&gt; &amp; 'q' · Test Site</title>"))
        #expect(html.contains(#"<h1>&lt;/script&gt;"#))
        let block = SchemaOrgValidator.jsonLDBlocks(in: html)[0]
        let decoded = try JSONSerialization.jsonObject(with: Data(block.utf8)) as! [String: Any]
        let graph = decoded["@graph"] as! [[String: Any]]
        #expect(graph.contains { $0["headline"] as? String == hostile })
    }

    @Test func externalLinkRejectsScriptURLs() async {
        await #expect(processExitsWith: .failure) {
            _ = ExternalLink("javascript:alert(1)") { "x" }
        }
    }
}
