import Foundation

/// A build failure listing every problem found, not just the first.
public struct SiteBuildError: Error, CustomStringConvertible, Sendable {
    public let problems: [String]

    public init(_ problems: [String]) {
        self.problems = problems
    }

    public var description: String {
        "Build failed with \(problems.count) problem\(problems.count == 1 ? "" : "s"):\n" + problems.map { "  - " + $0 }.joined(separator: "\n")
    }
}

/// One route the static build will write, with the page type that renders it.
public struct PlannedRoute<Route: Routable>: Sendable {
    public let route: Route
    public let pageName: String
}

/// Collects every prerendered route from the site's pages and checks the route table:
/// each route is claimed by the page that renders it, paths are unique, and prerendered
/// routes carry no query string.
public func planRoutes<Route>(for site: Site<Route>) async throws -> [PlannedRoute<Route>] {
    var planned: [PlannedRoute<Route>] = []
    var problems: [String] = []
    var seenPaths: [String: String] = [:]
    for pageType in site.pages {
        let name = String(describing: pageType)
        let routes: [Route]
        switch pageType {
        case let prerendered as any PrerenderedPage<Route>.Type: routes = try await prerendered.routes(in: site)
        case let onDemand as any OnDemandPage<Route>.Type: routes = try await onDemand.sitemapRoutes(in: site)
        default:
            problems.append("\(name) conforms to Page directly; conform to PrerenderedPage or OnDemandPage")
            continue
        }
        let expected: Rendering = pageType is any PrerenderedPage<Route>.Type ? .prerender : .onDemand
        for route in routes {
            if route.rendering != expected {
                problems.append(PageKindCheck.mismatch(route: route, pageType: site.page(route)))
                continue
            }
            let routedTo = site.page(route)
            if ObjectIdentifier(routedTo) != ObjectIdentifier(pageType) {
                problems.append("\(name).routes lists \(route.path), but the site routes it to \(routedTo)")
            }
            if route.rendering == .onDemand { continue }
            if !route.location.query.isEmpty {
                problems.append("\(route.path) is prerendered but has query parameters; make it .onDemand")
            }
            if route.location.segments.contains(where: { $0.isEmpty || $0.contains("/") || $0 == "." || $0 == ".." }) {
                problems.append("\(route) has a path segment that cannot be a directory name")
            }
            if let other = seenPaths[route.path] {
                problems.append("\(route.path) is listed by both \(other) and \(name)")
                continue
            }
            seenPaths[route.path] = name
            planned.append(PlannedRoute(route: route, pageName: name))
        }
    }
    if !problems.isEmpty { throw SiteBuildError(problems) }
    return planned
}

/// What a static build wrote.
public struct BuildReport: Sendable {
    public var pages: [String] = []
    /// Every redirect, flattened to one hop: page redirects and route history.
    public var redirects: [Redirect] = []
    public var files: [String] = []
    /// Headers written to `_headers` for every page, for the header report.
    public var pageHeaders: [(String, String)] = []
    /// What each prerendered route ships, for budgets and the size report.
    public var weights: [RouteWeight] = []
    /// How the compressed sizes in `weights` were measured.
    public var compression: CompressionMethod = .zlib
    /// Problems that do not stop the build: warning-level budgets, URLs that left the
    /// sitemap without a history entry.
    public var warnings: [String] = []
}

/// Renders every prerendered route to `outputDirectory`, plus `404.html`, hashed assets,
/// `sitemap.xml`, `robots.txt`, and `_headers` and `_redirects` files for static hosts.
public struct StaticBuilder<Route: Routable>: Sendable {
    public let site: Site<Route>
    public let outputDirectory: URL
    /// The previous deploy's sitemap, to warn about URLs that disappear without a history
    /// entry. Defaults to the `sitemap.xml` already in `outputDirectory`.
    public let previousSitemapDirectory: URL?

    static var marker: String { ".swift-astro-build" }

    public init(site: Site<Route>, outputDirectory: URL, previousSitemapDirectory: URL? = nil) {
        self.site = site
        self.outputDirectory = outputDirectory
        self.previousSitemapDirectory = previousSitemapDirectory
    }

    @discardableResult
    public func build() async throws -> BuildReport {
        let renderer = SiteRenderer(site: site)
        let planned = try await planRoutes(for: site)
        let builtPaths = Set(planned.map(\.route.path))
        var problems = HistoryCheck.problems(for: Route.self, built: planned.map(\.route))
        var outputs: [(path: String, contents: Data)] = []
        var report = BuildReport()
        var sitemap: [SitemapEntry] = []
        var anchorsByPath: [String: [String]] = [:]
        var fragmentLinks: [(from: String, link: FragmentLink)] = []
        var pageRedirects: [Redirect] = []
        var lastModified: [String: Date] = [:]
        var documents: [(path: String, html: Data)] = []
        for pageType in site.pages {
            guard let onDemand = pageType as? any OnDemandPage<Route>.Type else { continue }
            for route in try await onDemand.sitemapRoutes(in: site) where !site.robots.blocksAllCrawlers(route.path) {
                sitemap.append(SitemapEntry(url: site.url(for: route), lastModified: nil))
            }
        }

        for item in planned {
            let route = item.route
            do {
                switch try await renderer.render(route) {
                case .page(let page):
                    let html = Data(page.html.utf8)
                    outputs.append((filePath(for: route), html))
                    report.pages.append(route.path)
                    documents.append((route.path, html))
                    anchorsByPath[route.path] = page.anchors
                    fragmentLinks += page.fragmentLinks.map { (route.path, $0) }
                    if let date = page.lastModified { lastModified[route.path] = date }
                    for duplicate in Dictionary(grouping: page.anchors, by: { $0 }).filter({ $0.value.count > 1 }).keys.sorted() {
                        problems.append("\(route.path) has more than one heading with id \(duplicate)")
                    }
                    for linked in page.links {
                        guard let target = linked as? Route else { continue }
                        if target.rendering == .prerender && !builtPaths.contains(target.path) {
                            problems.append("\(route.path) links to \(target.path), which no page builds")
                        }
                    }
                    if page.noindex {
                        if site.robots.blocksAllCrawlers(route.path) {
                            problems.append("\(route.path) is noindex but robots.txt disallows it, so crawlers never see the noindex")
                        }
                    } else if !site.robots.blocksAllCrawlers(route.path) {
                        sitemap.append(SitemapEntry(url: site.url(for: route), lastModified: page.sitemapDate))
                    }
                case .redirect(let location, let permanent):
                    pageRedirects.append(Redirect(from: route.path, to: location, permanent: permanent))
                }
            } catch PageError.notFound {
                problems.append("\(route.path) (\(item.pageName)) threw PageError.notFound while prerendering")
            } catch PageError.unauthorized {
                problems.append("\(route.path) (\(item.pageName)) threw PageError.unauthorized; prerendered pages cannot depend on a request")
            } catch {
                problems.append("\(route.path) (\(item.pageName)) failed: \(error)")
            }
        }

        // Typed fragments: each link names an anchor of the page its route renders with,
        // and the heading is on the built page. On-demand targets are checked for the owner
        // here and for the id in `checkEveryRoute`.
        problems += PageKindCheck.problems(site: site, links: fragmentLinks, anchors: anchorsByPath)

        // Budgets: measure every document and site-wide asset in one compression pass.
        (report.weights, report.compression) = try weights(of: documents)
        // BENCHMARK PATCH 3: look routes up by path once instead of a linear search per page
        // (quadratic: about 90% of a 5,000-page build).
        let routeByPath = Dictionary(planned.map { ($0.route.path, $0.route) }, uniquingKeysWith: { first, _ in first })
        for weight in report.weights {
            guard let route = routeByPath[weight.path] else { continue }
            let budget = site.budgets.budget(for: route)
            let violations = weight.violations(of: budget)
            switch budget.severity {
            case .error: problems += violations
            case .warning: report.warnings += violations
            case .off: break
            }
        }
        if !problems.isEmpty { throw SiteBuildError(problems) }

        // Redirects: page redirects plus route history, one hop each.
        report.redirects = try HistoryCheck.flatten(pageRedirects + HistoryCheck.redirects(for: Route.self))
        for redirect in report.redirects where !redirect.from.contains(":") {
            let segments = redirect.from.split(separator: "/").map(String.init)
            outputs.append(((segments + ["index.html"]).joined(separator: "/"), Data(redirectPage(to: redirect.to).utf8)))
        }

        // URLs from the previous deploy's sitemap that now go nowhere.
        let newSitemapPaths = Set(sitemap.map { String($0.url.dropFirst(site.baseURL.count)) })
        if let previous = SitemapReader.locations(inDirectory: previousSitemapDirectory ?? outputDirectory) {
            for loc in previous where loc.hasPrefix(site.baseURL) {
                let path = String(loc.dropFirst(site.baseURL.count))
                guard !newSitemapPaths.contains(path), let location = RouteLocation(path: path) else { continue }
                if builtPaths.contains(path) { continue }
                if let (_, target) = Route.historicalRedirect(for: location.segments) {
                    // A pattern with captures: give this concrete old URL its own redirect page.
                    let file = (location.segments + ["index.html"]).joined(separator: "/")
                    if !outputs.contains(where: { $0.path == file }) {
                        outputs.append((file, Data(redirectPage(to: target.path).utf8)))
                    }
                    continue
                }
                report.warnings.append("\(path) was in the previous sitemap but no page or route history entry covers it; add a RouteChange")
            }
        }

        let notFound = try await renderer.renderStatusPage(site.notFound, status: 404)
        outputs.append(("404.html", Data(notFound.html.utf8)))

        for asset in site.assets {
            outputs.append((String(asset.href.dropFirst()), try asset.data()))
        }
        for file in Sitemap.files(for: sitemap, baseURL: site.baseURL) {
            outputs.append((file.name, Data(file.contents.utf8)))
        }
        outputs.append(("robots.txt", Data(site.robots.render(sitemapURL: site.baseURL + "/sitemap.xml", stage: site.stage).utf8)))
        report.pageHeaders = site.security.pageHeaders(stage: site.stage, target: .staticHost)
        outputs.append(("_headers", Data(headersFile(pageHeaders: report.pageHeaders, lastModified: lastModified).utf8)))
        outputs.append(("_redirects", Data(redirectsFile(report.redirects).utf8)))

        // The index the production server reads: one ETag and content date per page.
        var index = DistIndex()
        for (path, html) in documents {
            index.pages[path] = DistIndex.Entry(etag: DistIndex.etag(for: html), lastModified: lastModified[path])
        }
        try prepareOutputDirectory(index: index)
        for output in outputs {
            let url = outputDirectory.appending(path: output.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.contents.write(to: url, options: .atomic)
            report.files.append(output.path)
        }
        return report
    }

    func filePath(for route: Route) -> String {
        (route.location.segments + ["index.html"]).joined(separator: "/")
    }

    /// Each document plus the site-wide assets every page loads. Phase 1 pages share one
    /// set of stylesheets and the favicon; per-page assets arrive with Image and islands.
    private func weights(of documents: [(path: String, html: Data)]) throws -> ([RouteWeight], CompressionMethod) {
        let shared = site.stylesheets + (site.favicon.map { [$0] } ?? [])
        let assetData = try shared.map { try $0.data() }
        let (sizes, method) = ByteMeasure.compressedSizes(documents.map(\.html) + assetData)
        let assetSizes = Array(sizes.suffix(shared.count))
        let weights = documents.enumerated().map { index, document in
            var contributors = [RouteWeight.Contributor(kind: .html, name: document.path, size: ByteSize(bytes: sizes[index]), uncompressed: document.html.count)]
            for (offset, asset) in shared.enumerated() {
                let kind: RouteWeight.Kind = asset == site.favicon ? .other : ByteMeasure.contentKind(of: asset)
                contributors.append(RouteWeight.Contributor(kind: kind, name: asset.source, size: ByteSize(bytes: assetSizes[offset]), uncompressed: assetData[offset].count))
            }
            return RouteWeight(path: document.path, contributors: contributors)
        }
        return (weights, method)
    }

    /// Only deletes a directory this builder created, so `--out .` cannot wipe a project.
    private func prepareOutputDirectory(index: DistIndex) throws {
        let fm = FileManager.default
        let marker = outputDirectory.appending(path: Self.marker)
        if fm.fileExists(atPath: outputDirectory.path) {
            let contents = try fm.contentsOfDirectory(atPath: outputDirectory.path)
            guard contents.isEmpty || fm.fileExists(atPath: marker.path) else {
                throw SiteBuildError(["\(outputDirectory.path) exists and was not created by swift-astro; refusing to overwrite it"])
            }
            try fm.removeItem(at: outputDirectory)
        }
        try fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        // The marker doubles as the index for `SiteServer(site:prebuilt:)`.
        try index.encoded().write(to: marker)
    }

    private func redirectPage(to location: String) -> String {
        let target = site.baseURL + location
        let escaped = target.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;")
        return "<!DOCTYPE html><html lang=\"\(site.language)\"><head><meta charset=\"utf-8\"><title>Redirecting</title><meta http-equiv=\"refresh\" content=\"0; url=\(escaped)\"><link rel=\"canonical\" href=\"\(escaped)\"><meta name=\"robots\" content=\"noindex\"></head><body><a href=\"\(escaped)\">\(escaped)</a></body></html>"
    }

    private func headersFile(pageHeaders: [(String, String)], lastModified: [String: Date]) -> String {
        var out = "# Netlify / Cloudflare Pages header rules, generated by swift-astro.\n/*\n"
        for (name, value) in pageHeaders { out += "  \(name): \(value)\n" }
        out += "  Cache-Control: public, max-age=0, must-revalidate\n"
        out += "\n/_astro/*\n"
        for (name, value) in site.security.assetHeaders(stage: site.stage) { out += "  \(name): \(value)\n" }
        // Hosts add ETags themselves; Last-Modified comes from each page's content date.
        for (path, date) in lastModified.sorted(by: { $0.key < $1.key }) {
            out += "\n\(path)\n  Last-Modified: \(HTTPDate.string(date))\n"
        }
        return out
    }

    private func redirectsFile(_ redirects: [Redirect]) -> String {
        var out = "# Netlify / Cloudflare Pages redirects, generated by swift-astro from route history.\n"
        for redirect in redirects {
            out += "\(redirect.from) \(redirect.to) \(redirect.permanent ? 308 : 307)\n"
        }
        return out
    }
}

// MARK: - Sitemap

struct SitemapEntry: Sendable {
    let url: String
    let lastModified: Date?
}

enum Sitemap {
    static let maxURLs = 50_000

    /// One `sitemap.xml`, or past 50,000 URLs a sitemap index plus numbered sitemaps.
    static func files(for entries: [SitemapEntry], baseURL: String) -> [(name: String, contents: String)] {
        let sorted = entries.sorted { $0.url < $1.url }
        if sorted.count <= maxURLs {
            return [("sitemap.xml", urlset(sorted))]
        }
        var files: [(String, String)] = []
        var index = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<sitemapindex xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n"
        for (number, start) in stride(from: 0, to: sorted.count, by: maxURLs).enumerated() {
            let name = "sitemap-\(number + 1).xml"
            files.append((name, urlset(Array(sorted[start..<min(start + maxURLs, sorted.count)]))))
            index += "  <sitemap><loc>\(xmlEscape(baseURL + "/" + name))</loc></sitemap>\n"
        }
        index += "</sitemapindex>\n"
        return [("sitemap.xml", index)] + files
    }

    private static func urlset(_ entries: [SitemapEntry]) -> String {
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n"
        for entry in entries {
            out += "  <url><loc>\(xmlEscape(entry.url))</loc>"
            if let date = entry.lastModified { out += "<lastmod>\(ISODate.day(date))</lastmod>" }
            out += "</url>\n"
        }
        return out + "</urlset>\n"
    }

    static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
