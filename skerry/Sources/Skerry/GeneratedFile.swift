import Foundation

/// A text file the site generates at a fixed path, such as `/feed.xml`, `/humans.txt` or a
/// JSON index. The static build writes it to `dist/` after the pages, and `SiteServer`
/// serves the same bytes: from the build in production, generated per request in
/// development. Its `Content-Type` comes from the extension (`txt`, `xml` or `json`), so
/// static hosts and the server agree.
public struct GeneratedFile<Route: Routable>: Sendable {
    /// Where the file is served, such as `/feed.xml` or `/blog/feed.xml`.
    public let path: String
    let generate: @Sendable (Site<Route>) async throws -> Output
    /// Set for feeds, so every page links to them for autodiscovery.
    let feed: FeedLink?

    struct Output: Sendable {
        var data: Data
        /// Routes the file links to, checked against the build like a page's links.
        var links: [Route] = []
        var problems: [String] = []
    }

    struct FeedLink: Sendable {
        let format: FeedFormat
        /// Nil for the site's name.
        let title: String?
    }

    init(path: String, feed: FeedLink? = nil, generate: @escaping @Sendable (Site<Route>) async throws -> Output) {
        self.path = path
        self.feed = feed
        self.generate = generate
    }

    /// A file of raw bytes.
    public init(_ path: String, contents: @escaping @Sendable (Site<Route>) async throws -> Data) {
        self.init(path: path) { Output(data: try await contents($0)) }
    }

    /// A text file, written as UTF-8.
    public static func text(_ path: String, _ text: @escaping @Sendable (Site<Route>) async throws -> String) -> Self {
        Self(path: path) { Output(data: Data(try await text($0).utf8)) }
    }

    /// A JSON file, encoded with sorted keys so the output is byte-for-byte stable.
    public static func json<Value: Encodable>(_ path: String, _ value: @escaping @Sendable (Site<Route>) async throws -> Value) -> Self {
        Self(path: path) { site in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return Output(data: try encoder.encode(try await value(site)))
        }
    }

    /// An RSS 2.0, Atom 1.0 or JSON Feed 1.1 feed of the items `items` returns, newest
    /// first. Every page links to it with `<link rel="alternate">`, so readers find it.
    /// `title` defaults to the site's name and `description` to the site's description.
    public static func feed(
        _ path: String = "/feed.xml",
        format: FeedFormat = .atom,
        title: String? = nil,
        description: String? = nil,
        items: @escaping @Sendable (Site<Route>) async throws -> [FeedItem<Route>]
    ) -> Self {
        Self(path: path, feed: FeedLink(format: format, title: title)) { site in
            let feed = FeedDocument(
                site: site, path: path, format: format, title: title ?? site.name,
                description: description ?? site.description, items: try await items(site)
            )
            return Output(data: Data(feed.render().utf8), links: feed.items.map(\.route), problems: feed.problems)
        }
    }

    /// The `Content-Type` for the file's extension, or nil when it has none the framework
    /// serves.
    var contentType: String? {
        switch (path as NSString).pathExtension.lowercased() {
        case "txt": "text/plain; charset=utf-8"
        case "xml": "application/xml; charset=utf-8"
        case "json": "application/json; charset=utf-8"
        default: nil
        }
    }

    /// The path inside `dist/`.
    var file: String { String(path.dropFirst()) }

    var segments: [String] { path.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init) }

    /// Problems with the path itself, before anything is generated.
    func pathProblems() -> [String] {
        guard path.hasPrefix("/"), !path.hasSuffix("/"), !segments.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            return ["generated file \(path) needs an absolute path to a file, such as /feed.xml"]
        }
        var problems: [String] = []
        if contentType == nil {
            problems.append("generated file \(path) needs a .txt, .xml or .json extension, so static hosts send the right Content-Type")
        }
        let first = segments[0]
        let ownedByBuild = ["robots.txt", "sitemap.xml", "_routes.json"].contains(first) || (first.hasPrefix("sitemap-") && first.hasSuffix(".xml"))
        if (segments.count == 1 && ownedByBuild) || first == "_skerry" {
            problems.append("generated file \(path) is a path the build writes itself")
        }
        if let feed {
            let wanted = feed.format == .json ? "json" : "xml"
            if (path as NSString).pathExtension.lowercased() != wanted {
                problems.append("feed \(path) is \(feed.format.rawValue), so its path needs a .\(wanted) extension")
            }
        }
        return problems
    }
}

// MARK: - Feeds

/// A feed's format. Atom is the default: unlike RSS 2.0 it has unambiguous dates, ids and
/// update times.
public enum FeedFormat: String, Sendable {
    case rss
    case atom
    case json

    /// The MIME type for `<link rel="alternate">`.
    var mediaType: String {
        switch self {
        case .rss: "application/rss+xml"
        case .atom: "application/atom+xml"
        case .json: "application/feed+json"
        }
    }
}

/// One entry in a feed. Its URL and id are the route's absolute URL, so a renamed route
/// changes both, as it does for the page.
public struct FeedItem<Route: Routable>: Sendable {
    public var route: Route
    public var title: String
    /// Plain text shown by readers; escaped, never markup.
    public var summary: String?
    public var published: Date
    public var updated: Date?
    /// Defaults to the site's publisher.
    public var author: String?

    public init(route: Route, title: String, summary: String? = nil, published: Date, updated: Date? = nil, author: String? = nil) {
        self.route = route
        self.title = title
        self.summary = summary
        self.published = published
        self.updated = updated
        self.author = author
    }
}

/// Renders one feed. Items are sorted newest first, then by URL, so output is stable.
struct FeedDocument<Route: Routable> {
    let site: Site<Route>
    let path: String
    let format: FeedFormat
    let title: String
    let description: String?
    let items: [FeedItem<Route>]

    init(site: Site<Route>, path: String, format: FeedFormat, title: String, description: String?, items: [FeedItem<Route>]) {
        self.site = site
        self.path = path
        self.format = format
        self.title = title
        self.description = description
        self.items = items.sorted { ($0.published, site.url(for: $1.route)) > ($1.published, site.url(for: $0.route)) }
    }

    var feedURL: String { site.baseURL + path }
    var homeURL: String { site.baseURL + "/" }

    /// The newest date in the feed; an empty feed has none, and is a build error.
    var updated: Date? { items.map { $0.updated ?? $0.published }.max() }

    var problems: [String] {
        var problems: [String] = []
        if items.isEmpty { problems.append("feed \(path) has no items") }
        for item in items where item.title.isEmpty { problems.append("feed \(path) has an item without a title: \(item.route.path)") }
        for (url, count) in Dictionary(grouping: items, by: { site.url(for: $0.route) }).mapValues(\.count) where count > 1 {
            problems.append("feed \(path) lists \(url) \(count) times")
        }
        return problems.sorted()
    }

    func render() -> String {
        switch format {
        case .rss: rss()
        case .atom: atom()
        case .json: json()
        }
    }

    private func x(_ s: String) -> String { Sitemap.xmlEscape(s) }

    private func rss() -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<rss version=\"2.0\" xmlns:atom=\"http://www.w3.org/2005/Atom\">\n<channel>\n"
        out += "  <title>\(x(title))</title>\n  <link>\(x(homeURL))</link>\n"
        out += "  <description>\(x(description ?? title))</description>\n  <language>\(x(site.language))</language>\n"
        out += "  <atom:link href=\"\(x(feedURL))\" rel=\"self\" type=\"\(format.mediaType)\"/>\n"
        if let updated { out += "  <lastBuildDate>\(HTTPDate.string(updated))</lastBuildDate>\n" }
        for item in items {
            let url = x(site.url(for: item.route))
            out += "  <item>\n    <title>\(x(item.title))</title>\n    <link>\(url)</link>\n    <guid isPermaLink=\"true\">\(url)</guid>\n"
            out += "    <pubDate>\(HTTPDate.string(item.published))</pubDate>\n"
            if let summary = item.summary { out += "    <description>\(x(summary))</description>\n" }
            out += "  </item>\n"
        }
        return out + "</channel>\n</rss>\n"
    }

    private func atom() -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<feed xmlns=\"http://www.w3.org/2005/Atom\" xml:lang=\"\(x(site.language))\">\n"
        out += "  <title>\(x(title))</title>\n"
        if let description { out += "  <subtitle>\(x(description))</subtitle>\n" }
        out += "  <id>\(x(feedURL))</id>\n"
        out += "  <link rel=\"self\" type=\"\(format.mediaType)\" href=\"\(x(feedURL))\"/>\n"
        out += "  <link rel=\"alternate\" type=\"text/html\" href=\"\(x(homeURL))\"/>\n"
        if let updated { out += "  <updated>\(ISODate.timestamp(updated))</updated>\n" }
        out += "  <author><name>\(x(site.publisher.name))</name></author>\n"
        for item in items {
            let url = x(site.url(for: item.route))
            out += "  <entry>\n    <title>\(x(item.title))</title>\n    <link rel=\"alternate\" type=\"text/html\" href=\"\(url)\"/>\n    <id>\(url)</id>\n"
            out += "    <published>\(ISODate.timestamp(item.published))</published>\n    <updated>\(ISODate.timestamp(item.updated ?? item.published))</updated>\n"
            if let author = item.author { out += "    <author><name>\(x(author))</name></author>\n" }
            if let summary = item.summary { out += "    <summary>\(x(summary))</summary>\n" }
            out += "  </entry>\n"
        }
        return out + "</feed>\n"
    }

    private func json() -> String {
        var feed = JSONObject()
        feed.set("version", "https://jsonfeed.org/version/1.1")
        feed.set("title", title)
        feed.set("home_page_url", homeURL)
        feed.set("feed_url", feedURL)
        feed.set("description", description)
        feed.set("language", site.language)
        feed.set("authors", JSON.array([.object([("name", .string(site.publisher.name))])]))
        feed.set("items", JSON.array(items.map { item -> JSON in
            let url = site.url(for: item.route)
            var entry = JSONObject()
            entry.set("id", url)
            entry.set("url", url)
            entry.set("title", item.title)
            entry.set("summary", item.summary)
            entry.set("date_published", ISODate.timestamp(item.published))
            entry.set("date_modified", item.updated.map(ISODate.timestamp))
            entry.set("authors", item.author.map { JSON.array([.object([("name", .string($0))])]) })
            return entry.json
        }))
        return feed.json.serialized() + "\n"
    }
}

// MARK: - Build checks

enum GeneratedFileCheck {
    /// Path problems, duplicates, and files whose path a built route needs as a directory.
    static func problems<Route: Routable>(site: Site<Route>, built: [Route]) -> [String] {
        var problems = site.generatedFiles.flatMap { $0.pathProblems() }
        for (path, count) in Dictionary(grouping: site.generatedFiles, by: \.path).mapValues(\.count) where count > 1 {
            problems.append("generated file \(path) is declared \(count) times")
        }
        let files = Dictionary(site.generatedFiles.map { ($0.segments, $0.path) }, uniquingKeysWith: { first, _ in first })
        for route in built {
            let segments = route.location.segments
            for length in stride(from: segments.count, through: 1, by: -1) {
                if let path = files[Array(segments.prefix(length))] {
                    problems.append("generated file \(path) is where \(route.path) needs a directory")
                }
            }
        }
        return problems.sorted()
    }
}
