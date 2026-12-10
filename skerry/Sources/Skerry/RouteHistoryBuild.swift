import Foundation

/// A redirect the build or server answers: from an old path or pattern to a current path.
/// Paths are relative to the site's root; the build adds ``Site/basePath`` in `_redirects`.
public struct Redirect: Sendable, Hashable {
    /// A literal path (`/promo`) or a host pattern (`/blog/:slug`).
    public let from: String
    public let to: String
    public let permanent: Bool
}

/// Collisions in a site's route history and `Site(redirects:)`, and redirect targets that
/// no page builds.
public func validateRouteHistory<Route>(_ site: Site<Route>) async throws -> [String] {
    let built = try await planRoutes(for: site).map(\.route)
    return HistoryCheck.problems(site: site, built: built) + SiteRedirectCheck.problems(site: site, built: built)
}

/// Checks a route enum's history against the current routes.
enum HistoryCheck {
    /// Collisions: an old pattern that matches a current route would shadow or be shadowed.
    static func problems<Route: Routable>(site: Site<Route>, built: [Route]) -> [String] {
        var problems: [String] = []
        var seen: Set<String> = []
        for entry in Route.history {
            let pattern = entry.pattern
            if !seen.insert(pattern.description).inserted {
                problems.append("route history lists \(pattern) twice")
            }
            if !pattern.hasCaptures {
                let segments = pattern.parts.map { if case .literal(let s) = $0 { s } else { "" } }
                if let current = Route(location: RouteLocation(segments)) {
                    problems.append("route history entry \(pattern) collides with the current route \(current.path)")
                }
                let target = entry.target(RouteCaptures([:]))
                if site.rendering(of: target) == .prerender && !built.contains(target) {
                    problems.append("route history entry \(pattern) redirects to \(target.path), which no page builds")
                }
            } else {
                let placeholders = pattern.parts.map { part in
                    switch part {
                    case .literal(let s): s
                    case .capture(let name): ":" + name
                    }
                }
                if let current = Route(location: RouteLocation(placeholders)) {
                    problems.append("route history entry \(pattern) collides with the current route pattern \(current.path)")
                } else if let current = built.first(where: { pattern.match($0.location.segments) != nil }) {
                    problems.append("route history entry \(pattern) collides with the current route \(current.path)")
                }
            }
        }
        return problems
    }

    /// The redirects for a host redirect file. Patterns with captures map to a target
    /// pattern by running the history closure on `:name` placeholders.
    static func redirects<Route: Routable>(for routeType: Route.Type) -> [Redirect] {
        Route.history.map { entry in
            Redirect(from: entry.pattern.description, to: entry.target(entry.pattern.placeholderCaptures).path, permanent: true)
        }
    }

    /// Follows chains so every redirect is one hop; throws on a loop.
    static func flatten(_ redirects: [Redirect]) throws -> [Redirect] {
        let byFrom = Dictionary(redirects.map { (normalize($0.from), $0) }, uniquingKeysWith: { first, _ in first })
        var problems: [String] = []
        let flattened = redirects.map { redirect -> Redirect in
            var target = redirect.to
            var permanent = redirect.permanent
            var visited: Set<String> = [normalize(redirect.from)]
            while let next = byFrom[normalize(target)] {
                guard visited.insert(normalize(target)).inserted else {
                    problems.append("redirect loop through \(redirect.from)")
                    break
                }
                target = next.to
                permanent = permanent && next.permanent
            }
            return Redirect(from: redirect.from, to: target, permanent: permanent)
        }
        if !problems.isEmpty { throw SiteBuildError(Array(Set(problems)).sorted()) }
        return flattened
    }

    static func normalize(_ path: String) -> String {
        path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

enum SitemapReader {
    /// `<loc>` values from a sitemap or sitemap index (and the sitemaps it lists) in a directory.
    static func locations(inDirectory directory: URL) -> [String]? {
        locations(file: directory.appending(path: "sitemap.xml"), directory: directory)
    }

    static func locations(file: URL, directory: URL) -> [String]? {
        guard let xml = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let locs = xml.components(separatedBy: "<loc>").dropFirst().compactMap { $0.components(separatedBy: "</loc>").first }
            .map { $0.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&quot;", with: "\"") }
        guard xml.contains("<sitemapindex") else { return locs }
        return locs.flatMap { loc -> [String] in
            let name = String(loc.split(separator: "/").last ?? "")
            return locations(file: directory.appending(path: name), directory: directory) ?? []
        }
    }
}

/// IMF-fixdate (`Wed, 14 Oct 2026 09:00:00 GMT`), formatted by hand: it is written once
/// per page into `_headers` and once per response by the server.
enum HTTPDate {
    private static let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private static func two(_ n: Int32) -> String { n < 10 ? "0\(n)" : "\(n)" }

    static func string(_ date: Date) -> String {
        var seconds = time_t(date.timeIntervalSince1970.rounded(.down))
        var t = tm()
        gmtime_r(&seconds, &t)
        return "\(days[Int(t.tm_wday)]), \(two(t.tm_mday)) \(months[Int(t.tm_mon)]) \(t.tm_year + 1900) \(two(t.tm_hour)):\(two(t.tm_min)):\(two(t.tm_sec)) GMT"
    }

    static func parse(_ string: String) -> Date? {
        // "Wed, 14 Oct 2026 09:00:00 GMT"
        let parts = string.split(separator: " ")
        guard parts.count == 6, parts[5] == "GMT", let day = Int(parts[1]), let month = months.firstIndex(of: String(parts[2])),
              let year = Int(parts[3]) else { return nil }
        let clock = parts[4].split(separator: ":").compactMap { Int($0) }
        guard clock.count == 3 else { return nil }
        var components = DateComponents()
        (components.year, components.month, components.day) = (year, month + 1, day)
        (components.hour, components.minute, components.second) = (clock[0], clock[1], clock[2])
        return Calendar.utc.date(from: components)
    }
}
