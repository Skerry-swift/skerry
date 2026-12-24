import Foundation

extension Site {
    /// The `href` for a path written as text, recording the route it names on the page.
    @Sendable func resolveLink(_ text: String, in context: RenderContext) -> String? {
        var rest = text[...], fragment: String?, query: String?
        if let mark = rest.firstIndex(of: "#") {
            fragment = String(rest[rest.index(after: mark)...])
            rest = rest[..<mark]
        }
        if let mark = rest.firstIndex(of: "?") {
            query = String(rest[rest.index(after: mark)...])
            rest = rest[..<mark]
        }
        let path = String(rest)
        let suffix = fragment.map { "#" + $0 } ?? ""
        if let location = RouteLocation(path: path, query: query), let route = Route(location: location) {
            context.record(route)
            if let id = fragment?.removingPercentEncoding, Fragment.isValidID(id) { context.record(route, anchor: Fragment(id)) }
            return context.href(route.path) + suffix
        }
        let files = ["/sitemap.xml", "/robots.txt"] + fixedFiles.map(\.path) + generatedFiles.map(\.path)
        return files.contains(path) ? context.href(path) + (query.map { "?" + $0 } ?? "") + suffix : nil
    }
}
