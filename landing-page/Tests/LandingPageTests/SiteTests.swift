import Testing
import Skerry
import SkerryTesting
@testable import LandingPage

let site = makeSite(url: "https://skerry-swift.github.io")

@Test func everyRouteRendersAndRoundTrips() async throws {
    let check = try await checkEveryRoute(site)
    let guides = try await orderedGuides().map(\.route.path)
    #expect(guides.count > 10 && Set(guides).count == guides.count)
    #expect(check.prerendered.sorted() == (["/", "/about/", "/privacy/"] + guides).sorted())
    #expect(check.onDemand.isEmpty)
}

@Test func structuredDataIsValid() async throws {
    for (path, html) in try await checkEveryRoute(site).html {
        let report = SchemaOrgValidator.validate(html: html)
        #expect(report.errors.isEmpty, "\(path): \(report)")
    }
}

/// Every page has its own place, so none is left out of the reading order or ties with another.
@Test func guidesHaveAnOrder() async throws {
    let all = try await orderedGuides()
    #expect(all.first?.route == .docs)
    for group in GuideGroup.allCases {
        let orders = all.filter { $0.group == group }.map(\.order)
        #expect(orders == Array(1...orders.count), "\(group)")
    }
}

@Test func homeDescribesTheProjectAndItsQuestions() async throws {
    let blocks = SchemaOrgValidator.jsonLDBlocks(in: try await render(Route.home, in: site))
    #expect(blocks.count == 1)
    let graph = try #require(blocks.first)
    #expect(graph.contains("SoftwareSourceCode") && graph.contains("acceptedAnswer"))
}

@Test func securityHeadersAreStrict() async throws {
    for route in [Route.home, .docs, .guide(slug: "forms"), .about, .privacy] {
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
