import Foundation
import SwiftAstro

/// Renders a page value as the full HTML document it would be served as at `route`.
public func render<P: PageContent>(_ page: P, at route: P.Route, in site: Site<P.Route>) async throws -> String {
    try await SiteRenderer(site: site).render(content: page, at: route).html
}

/// Loads and renders a route through its page's `load`, exactly as the static build does.
public func render<Route: Routable>(_ route: Route, in site: Site<Route>, request: RequestInfo? = nil) async throws -> String {
    switch try await SiteRenderer(site: site).render(route, request: request) {
    case .page(let page): return page.html
    case .redirect(let location, _): return "redirect: \(location)"
    }
}

/// What ``checkEveryRoute(_:)`` rendered.
public struct RouteCheck: Sendable {
    public var prerendered: [String] = []
    public var onDemand: [String] = []
    /// HTML for every rendered path, for further checks.
    public var html: [String: String] = [:]
}

/// Walks every prerendered route and every route a `Link` points at, and fails with all
/// problems found: a route that throws, a `location` that does not parse back to the same
/// case, or a link to a route that does not render. The not-found page is rendered too.
@discardableResult
public func checkEveryRoute<Route: Routable>(_ site: Site<Route>) async throws -> RouteCheck {
    let renderer = SiteRenderer(site: site)
    var check = RouteCheck()
    var problems: [String] = []
    var queue = try await planRoutes(for: site).map(\.route)
    var seen = Set<Route>()
    // On-demand pages render with an empty request, the way a crawler would fetch them.
    let emptyRequest = RequestInfo(method: "GET", headers: [:])

    var anchors: [String: [String]] = [:]
    var fragmentLinks: [(from: String, link: FragmentLink)] = []
    problems += try await validateRouteHistory(site)

    while let route = queue.first {
        queue.removeFirst()
        guard seen.insert(route).inserted else { continue }
        if Route(location: route.location) != route {
            problems.append("\(route) has location \(route.path), which parses back to \(Route(location: route.location).map { "\($0)" } ?? "nothing")")
        }
        do {
            switch try await renderer.render(route, request: site.rendering(of: route) == .onDemand ? emptyRequest : nil) {
            case .page(let page):
                check.html[route.path] = page.html
                // The same render-time checks the static build fails on.
                problems += page.contentModelProblems.map { "\(route.path): \($0)" }
                anchors[route.path] = page.anchors
                fragmentLinks += page.fragmentLinks.map { (route.path, $0) }
                if site.rendering(of: route) == .prerender { check.prerendered.append(route.path) } else { check.onDemand.append(route.path) }
                for case let linked as Route in page.links where !seen.contains(linked) {
                    queue.append(linked)
                }
            case .redirect:
                break
            }
        } catch {
            problems.append("\(route.path) failed to render: \(error)")
        }
    }
    problems += PageKindCheck.problems(site: site, links: fragmentLinks, anchors: anchors)
    do {
        let notFound = try await renderer.renderStatusPage(site.notFound, status: 404)
        check.html["404"] = notFound.html
        problems += notFound.contentModelProblems.map { "404: \($0)" }
    } catch {
        problems.append("the not-found page failed to render: \(error)")
    }
    if !problems.isEmpty { throw SiteBuildError(problems) }
    return check
}
