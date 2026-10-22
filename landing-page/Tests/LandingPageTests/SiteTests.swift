import Testing
import SwiftAstro
import SwiftAstroTesting
@testable import LandingPage

let site = makeSite(url: "https://swift-astro.dev")

@Test func everyRouteRendersAndRoundTrips() async throws {
    let check = try await checkEveryRoute(site)
    #expect(check.prerendered.sorted() == ["/", "/about/", "/docs/", "/privacy/"])
    #expect(check.onDemand.isEmpty)
}

@Test(arguments: ["/", "/docs/", "/about/", "/privacy/"])
func structuredDataIsValid(path: String) async throws {
    let check = try await checkEveryRoute(site)
    let html = try #require(check.html[path])
    // Validate the framework's own block. The home page's hand-written second block
    // (SoftwareSourceCode, FAQPage) is outside the validator's known types and breaks its
    // "exactly one block" rule, so it is checked separately below.
    let first = try #require(SchemaOrgValidator.jsonLDBlocks(in: html).first)
    let report = SchemaOrgValidator.validate(jsonLD: first)
    #expect(report.errors.isEmpty, "\(path): \(report)")
}

@Test func homeHasExtraSchemaBlock() async throws {
    let html = try await render(Route.home, in: site)
    let blocks = SchemaOrgValidator.jsonLDBlocks(in: html)
    #expect(blocks.count == 2)
    let extra = try #require(blocks.last)
    let report = SchemaOrgValidator.validate(jsonLD: extra)
    // The only errors allowed are the two types the validator does not know.
    let unexpected = report.errors.filter { !$0.contains("unknown schema.org type SoftwareSourceCode") && !$0.contains("unknown schema.org type FAQPage") }
    #expect(unexpected.isEmpty, "\(report)")
    #expect(extra.contains("\"acceptedAnswer\""))
}

@Test func securityHeadersAreStrict() async throws {
    for route in [Route.home, .docs, .about, .privacy] {
        await expectHeaders(route, in: site, headers: strictSecurityHeaders)
    }
}

@Test func headingOutlineHasOneH1PerPage() async throws {
    let check = try await checkEveryRoute(site)
    for (path, html) in check.html {
        let h1s = html.components(separatedBy: "<h1").count - 1
        #expect(h1s == 1, "\(path) has \(h1s) h1 elements")
    }
}
