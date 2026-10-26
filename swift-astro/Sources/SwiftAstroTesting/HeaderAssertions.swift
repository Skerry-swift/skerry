import Foundation
import SwiftAstro
import Testing

/// What a response header should be.
public enum HeaderExpectation: Sendable, CustomStringConvertible {
    case equals(String)
    case contains(String)
    /// Present with any value.
    case present
    case absent

    func check(_ value: String?) -> Bool {
        switch self {
        case .equals(let expected): value == expected
        case .contains(let part): value?.contains(part) ?? false
        case .present: value != nil
        case .absent: value == nil
        }
    }

    public var description: String {
        switch self {
        case .equals(let v): "equal to \"\(v)\""
        case .contains(let v): "containing \"\(v)\""
        case .present: "present"
        case .absent: "absent"
        }
    }
}

/// Fetches a route through `SiteServer` (no sockets) and returns every way its status and
/// headers differ from what is expected. Pass a prebuilt server to check production.
public func headerProblems<Route: Routable>(
    _ route: Route,
    in site: Site<Route>,
    server: SiteServer<Route>? = nil,
    request: [String: String] = [:],
    status: Int? = 200,
    headers expected: KeyValuePairs<String, HeaderExpectation> = [:]
) async -> (response: ServedResponse, problems: [String]) {
    let server = server ?? SiteServer(site: site)
    let location = route.location
    let query = location.query.isEmpty ? nil : String(location.href.split(separator: "?", maxSplits: 1).last ?? "")
    let path = site.href(RouteLocation(location.segments).href)
    let response = await server.respond(method: "GET", path: path, query: query, headers: request)
    var problems: [String] = []
    if let status, response.status != status {
        problems.append("\(route.path): status is \(response.status), expected \(status)")
    }
    for (name, expectation) in expected {
        let value = response.header(name)
        if !expectation.check(value) {
            problems.append("\(route.path): \(name) is \(value.map { "\"\($0)\"" } ?? "absent"), expected \(expectation)")
        }
    }
    return (response, problems)
}

/// Swift Testing assertion: records an issue for each header or status that differs.
///
///     await expectHeaders(.post(slug: "hello"), in: site, headers: [
///         "Cache-Control": .equals("public, max-age=0, must-revalidate"),
///         "Content-Security-Policy": .contains("script-src 'none'"),
///         "ETag": .present,
///     ])
@discardableResult
public func expectHeaders<Route: Routable>(
    _ route: Route,
    in site: Site<Route>,
    server: SiteServer<Route>? = nil,
    request: [String: String] = [:],
    status: Int? = 200,
    headers expected: KeyValuePairs<String, HeaderExpectation> = [:],
    sourceLocation: SourceLocation = #_sourceLocation
) async -> ServedResponse {
    let (response, problems) = await headerProblems(route, in: site, server: server, request: request, status: status, headers: expected)
    for problem in problems {
        Issue.record(Comment(rawValue: problem), sourceLocation: sourceLocation)
    }
    return response
}

/// The security headers every page carries by default (DESIGN.md, Security headers),
/// for use with `expectHeaders`. Values that depend on the stage are only checked for
/// presence.
public let strictSecurityHeaders: KeyValuePairs<String, HeaderExpectation> = [
    "Content-Security-Policy": .contains("default-src 'self'"),
    "X-Content-Type-Options": .equals("nosniff"),
    "Referrer-Policy": .equals("strict-origin-when-cross-origin"),
    "X-Frame-Options": .equals("DENY"),
    "Cross-Origin-Opener-Policy": .present,
    "Permissions-Policy": .present,
    "Integrity-Policy": .present,
]
