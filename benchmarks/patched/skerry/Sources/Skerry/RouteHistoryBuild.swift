import Foundation

/// A redirect the build or server answers: from an old path or pattern to a current path.
public struct Redirect: Sendable, Hashable {
    /// A literal path (`/promo`) or a host pattern (`/blog/:slug`).
    public let from: String
    public let to: String
    public let permanent: Bool
}

/// Collisions in a site's route history, and history targets that no page builds.
public func validateRouteHistory<Route>(_ site: Site<Route>) async throws -> [String] {
    HistoryCheck.problems(for: Route.self, built: try await planRoutes(for: site).map(\.route))
}

/// Checks a route enum's history against the current routes.
enum HistoryCheck {
    /// Collisions: an old pattern that matches a current route would shadow or be shadowed.
    static func problems<Route: Routable>(for routeType: Route.Type, built: [Route]) -> [String] {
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
                if target.rendering == .prerender && !built.contains(target) {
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

enum HTTPDate {
    static func string(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.string(from: date)
    }

    static func parse(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.date(from: string)
    }
}
