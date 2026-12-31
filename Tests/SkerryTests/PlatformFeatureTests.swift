import Foundation
import Elementary
@testable import Skerry
import Testing

struct PlatformFeatureTests {
    private func rules(_ speculation: Speculation<TestRoute>, url: String? = nil) throws -> [String: Any] {
        var site = makeTestSite()
        site.speculation = speculation
        let file = try #require(site.speculationFile)
        return try #require(try JSONSerialization.jsonObject(with: Data(file.json.utf8)) as? [String: Any])
    }

    @Test func rulesExcludeWhatMustNotBeRequested() throws {
        let route = TestRoute.home
        let parsed = try rules(Speculation(prerender: [route], never: [route]))
        #expect(parsed["prerender"] == nil)
        #expect(parsed["prefetch"] != nil)
    }

    @Test func noRulesMeansNoFileAndNoHeader() {
        var site = makeTestSite()
        #expect(site.speculationHeaders.isEmpty)
        site.speculation = Speculation(prefetch: nil)
        #expect(site.speculationHeaders.isEmpty)
    }

    @Test func theHeaderNamesTheRulesFile() throws {
        var site = makeTestSite()
        site.speculation = Speculation()
        let file = try #require(site.speculationFile)
        #expect(site.speculationHeaders.map(\.1) == ["\"\(site.href(file.href))\""])
    }

    @Test func aPopoverAndItsButtonShareAnID() {
        let html = Popover(Fragment("menu"), title: "Menu") { "Links" }.render()
        #expect(html.contains(#"id="menu" popover="auto" role="dialog" aria-labelledby="menu-title""#))
        #expect(PopoverButton(opens: Fragment("menu")) { "Menu" }.render() == #"<button type="button" popovertarget="menu">Menu</button>"#)
    }

    @Test func transitionNamesBecomeClasses() {
        #expect(Elementary.div {}.transitionName("cover").render() == #"<div class="sk-vt-cover"></div>"#)
    }

    @Test func theServerSendsTheHeaderAndTheFile() async throws {
        var site = makeTestSite()
        site.speculation = Speculation()
        let file = try #require(site.speculationFile)
        let server = SiteServer(site: site)
        let page = await server.respond(method: "GET", path: "/")
        #expect(page.header("Speculation-Rules") == "\"\(file.href)\"")
        let rules = await server.respond(method: "GET", path: file.href)
        #expect(rules.header("Content-Type") == "application/speculationrules+json")
        #expect(String(decoding: rules.body, as: UTF8.self) == file.json)
    }
}
