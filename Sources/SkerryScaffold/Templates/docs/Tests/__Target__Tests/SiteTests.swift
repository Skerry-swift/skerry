import Testing
import Skerry
import SkerryTesting
@testable import {{Target}}

let site = makeSite(url: "https://example.com")

@Test func everyRouteRenders() async throws {
    let check = try await checkEveryRoute(site)
    #expect(check.prerendered.sorted() == (["/"] + (try await orderedGuides()).map { "/docs/\($0.id)/" }).sorted())
}

@Test func structuredDataIsValid() async throws {
    let check = try await checkEveryRoute(site)
    for (path, html) in check.html {
        let report = SchemaOrgValidator.validate(html: html)
        #expect(report.errors.isEmpty, "\(path): \(report)")
    }
}

@Test func everyPageHasOneMainHeading() async throws {
    let check = try await checkEveryRoute(site)
    for (path, html) in check.html {
        #expect(html.components(separatedBy: "<h1").count == 2, "\(path) should have exactly one h1")
    }
}

@Test func sidebarMarksTheCurrentPage() async throws {
    let html = try await render(Route.topic(slug: "basics"), in: site)
    #expect(html.contains("aria-current=\"page\""))
}

@Test func securityHeadersAreStrict() async {
    await expectHeaders(Route.home, in: site, headers: strictSecurityHeaders)
}
