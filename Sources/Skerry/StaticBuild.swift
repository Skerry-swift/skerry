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
        for route in routes {
            let routedTo = site.page(route)
            if ObjectIdentifier(routedTo) != ObjectIdentifier(pageType) {
                problems.append("\(name).routes lists \(route.path), but the site routes it to \(routedTo)")
            }
            if let problem = site.requirementProblem(for: route) { problems.append(problem) }
            if site.rendering(of: route) == .onDemand { continue }
            if !route.location.query.isEmpty {
                problems.append("\(route.path) is prerendered but has query parameters; render it with an OnDemandPage")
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
    /// Every redirect, flattened to one hop: page redirects, route history and `Site(redirects:)`.
    public var redirects: [Redirect] = []
    public var files: [String] = []
    /// Headers written to `_headers` for every page, for the header report.
    public var pageHeaders: [(String, String)] = []
    /// What each prerendered route ships, for budgets and the size report.
    public var weights: [RouteWeight] = []
    /// How the compressed sizes in `weights` were measured.
    public var compression: CompressionMethod = .zlib
    /// Pages measured in this build, reused from the previous build's index, and skipped
    /// because their budget is `.off`.
    public var measuredPages = 0
    public var reusedMeasurements = 0
    public var unmeasuredPages = 0
    /// Files left as they were because their contents had not changed.
    public var unchangedFiles = 0
    /// Files the previous build wrote that this one removed.
    public var removedFiles: [String] = []
    /// Problems that do not stop the build: warning-level budgets, URLs that left the
    /// sitemap without a history entry.
    public var warnings: [String] = []
    /// Headers the chosen static-host mode cannot deliver (``StaticHeaders/metaFallback``).
    public var unappliedHeaders: [String] = []
    /// Lines extensions add to the printed report, such as image encoding counts.
    public var notes: [String] = []
    /// Counts extensions report, such as `images.variants` and `images.encoded`.
    public var counters: [String: Int] = [:]
}

/// Renders every prerendered route to `outputDirectory`, plus `404.html`, hashed assets,
/// fixed files, `sitemap.xml`, `robots.txt`, the site's generated files, and `_headers` and
/// `_redirects` files for static hosts.
public struct StaticBuilder<Route: Routable>: Sendable {
    public let site: Site<Route>
    public let outputDirectory: URL
    /// The previous deploy's sitemap, to warn about URLs that disappear without a history
    /// entry. Defaults to the `sitemap.xml` already in `outputDirectory`.
    public let previousSitemapDirectory: URL?
    /// The `build` command's arguments, passed to extensions for their own options.
    public var arguments: [String] = []

    static var marker: String { OutputWriter.markerName }

    public init(site: Site<Route>, outputDirectory: URL, previousSitemapDirectory: URL? = nil) {
        self.concurrency = ProcessInfo.processInfo.activeProcessorCount
        self.site = site
        self.outputDirectory = outputDirectory
        self.previousSitemapDirectory = previousSitemapDirectory
    }

    /// What one prerendered route produced; the HTML itself is already on disk.
    struct PageSummary: Sendable {
        var path: String
        var file: String
        var etag: String
        var uncompressed: Int
        var compressedSize: Int?
        /// A size from the previous index for the same bytes and method, kept in the new
        /// index even when this build does not use it (budget off), so the cache survives.
        var carriedSize: Int?
        var measured = false
        var needsBinaryMeasurement = false
        var linkedPrerenderPaths: [String] = []
        var fragmentLinks: [FragmentLink] = []
        var anchors: [String] = []
        var lastModified: Date?
        var cacheControl: String
        var noindex: Bool
        var problems: [String] = []
        var warnings: [String] = []
        var layoutStylesheet: GeneratedStylesheet?
        var security: PageSecurity
        var records: [any Sendable] = []
        var preloads: [Preload] = []
    }

    enum PageOutcome: Sendable {
        case page(PageSummary)
        case redirect(Redirect)
        case failure(String)
    }

    /// Pages rendered at once; defaults to the number of cores.
    public var concurrency = ProcessInfo.processInfo.activeProcessorCount

    @discardableResult
    public func build() async throws -> BuildReport {
        var renderer = SiteRenderer(site: site)
        renderer.metaHeaders = site.staticHeaders == .metaFallback
        renderer.breadcrumbNames = BreadcrumbNameCache()
        let planned = try await planRoutes(for: site)
        // Paths are percent-encoded on every call, so compute each once.
        let plannedPaths = planned.map(\.route.path)
        let builtPaths = Set(plannedPaths)
        var problems = HistoryCheck.problems(site: site, built: planned.map(\.route)) + SiteRedirectCheck.problems(site: site, built: planned.map(\.route))
            + FixedFileCheck.problems(site: site) + GeneratedFileCheck.problems(site: site, built: planned.map(\.route))
            + site.extensions.flatMap { $0.problems(stage: site.stage, serving: false) }
        var report = BuildReport()
        // RFC 2606's example domains: the address was never set.
        let host = URL(string: site.baseURL)?.host?.lowercased() ?? ""
        if site.stage == .production, ["example.com", "example.org", "example.net"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            report.warnings.append("the site's address is \(site.baseURL), so canonical links and the sitemap point there; set SITE_URL to your own address before you publish")
        }
        var sitemap: [SitemapEntry] = []
        for pageType in site.pages {
            guard let onDemand = pageType as? any OnDemandPage<Route>.Type else { continue }
            for route in try await onDemand.sitemapRoutes(in: site) where !site.robots.blocksAllCrawlers(route.path) {
                sitemap.append(SitemapEntry(url: site.url(for: route), lastModified: nil))
            }
        }

        let writer = try OutputWriter(directory: outputDirectory)
        let method = ByteMeasure.method(for: site.budgets.measurement)
        report.compression = method

        // Render on every core, writing each page as soon as it is done. Results are kept
        // in route order, so the output and the report do not depend on scheduling.
        var outcomes = [PageOutcome?](repeating: nil, count: planned.count)
        let routes = planned.map(\.route)
        let pageNames = planned.map(\.pageName)
        let builder = self
        let pageRenderer = renderer
        let width = min(max(1, concurrency), planned.count)
        try await withThrowingTaskGroup(of: (Int, PageOutcome).self) { group in
            var next = 0
            while next < width {
                let i = next
                group.addTask {
                    (i, try await builder.renderOne(routes[i], path: plannedPaths[i], pageName: pageNames[i], renderer: pageRenderer, writer: writer, builtPaths: builtPaths, method: method))
                }
                next += 1
            }
            while let (index, outcome) = try await group.next() {
                outcomes[index] = outcome
                if next < routes.count {
                    let i = next
                    group.addTask {
                        (i, try await builder.renderOne(routes[i], path: plannedPaths[i], pageName: pageNames[i], renderer: pageRenderer, writer: writer, builtPaths: builtPaths, method: method))
                    }
                    next += 1
                }
            }
        }

        var summaries: [PageSummary] = []
        var pageRedirects: [Redirect] = []
        for outcome in outcomes {
            switch outcome {
            case .page(let summary)?: summaries.append(summary)
            case .redirect(let redirect)?: pageRedirects.append(redirect)
            case .failure(let message)?: problems.append(message)
            case nil: break
            }
        }

        var anchorsByPath: [String: [String]] = [:]
        var fragmentLinks: [(from: String, link: FragmentLink)] = []
        for summary in summaries {
            report.pages.append(summary.path)
            problems += summary.problems
            report.warnings += summary.warnings
            anchorsByPath[summary.path] = summary.anchors
            fragmentLinks += summary.fragmentLinks.map { (summary.path, $0) }
            for target in summary.linkedPrerenderPaths where !builtPaths.contains(target) {
                problems.append("\(summary.path) links to \(target), which no page builds")
            }
            if !summary.noindex && !site.robots.blocksAllCrawlers(summary.path) {
                var seen: Set<String> = []
                let images = (summary.records.compactMap { ($0 as? ImageListing).map { site.baseURL + $0.path } }
                    + site.extensions.flatMap { $0.sitemapImages(for: summary.records, baseURL: site.baseURL) }).filter { seen.insert($0).inserted }
                let videos = summary.records.compactMap { $0 as? VideoListing }.filter { seen.insert(site.baseURL + $0.path).inserted }
                sitemap.append(SitemapEntry(url: site.baseURL + summary.path, lastModified: summary.lastModified, images: Array(images.prefix(1_000)), videos: videos.map { $0.absolute(under: site.baseURL) }))
            }
        }

        // Status pages render before images are encoded, so their images are included.
        let notFound = try await renderer.renderStatusPage(site.notFound, status: 404)
        let errorPage = try await renderer.renderStatusPage(site.error, status: 500)

        // Indexable Public/ images and videos, at their permanent addresses.
        let permanent = (summaries.flatMap(\.records) + notFound.records + errorPage.records).compactMap { $0 as? PermanentFile }
        problems += PermanentFile.conflicts(permanent)
        for file in permanent {
            if let asset = file.asset { try writer.write(try asset.data(), to: String(file.path.dropFirst())) }
        }

        // Extensions (such as images) write files for what the pages recorded.
        var extensionContributors: [String: [RouteWeight.Contributor]] = [:]
        if !site.extensions.isEmpty {
            let pages = summaries.map { RenderedPageRecords(path: $0.path, records: $0.records) }
                + [notFound, errorPage].map { RenderedPageRecords(path: nil, records: $0.records) }
            let context = ExtensionBuildContext(outputDirectory: outputDirectory, concurrency: concurrency, arguments: arguments)
            for siteExtension in site.extensions {
                let result = try await siteExtension.build(pages, output: writer, context: context)
                problems += result.problems
                report.notes += result.notes
                report.counters.merge(result.counters) { $0 + $1 }
                extensionContributors.merge(result.contributors) { $0 + $1 }
            }
        }

        // Typed fragments: each link names an anchor of the page its route renders with,
        // and the heading is on the built page. On-demand targets are checked for the owner
        // here and for the id in `checkEveryRoute`.
        problems += PageKindCheck.problems(site: site, links: fragmentLinks, anchors: anchorsByPath)

        // Budgets: pages still unmeasured (new or changed, with a budget that is not off)
        // go to the brotli binary in parallel batches; then every measured page is checked.
        let pending = summaries.indices.filter { summaries[$0].needsBinaryMeasurement }
        if !pending.isEmpty {
            let files = pending.map { outputDirectory.appending(path: summaries[$0].file) }
            if let sizes = ByteMeasure.brotliSizes(ofFiles: files, quality: method.brotliQuality) {
                for (i, size) in zip(pending, sizes) { summaries[i].compressedSize = size; summaries[i].measured = true }
            } else {
                // The binary failed: measure in process, and say so in the report.
                report.compression = ByteMeasure.fallbackMethod
                for i in pending {
                    let data = (try? Data(contentsOf: files[pending.firstIndex(of: i)!])) ?? Data()
                    summaries[i].compressedSize = ByteMeasure.inProcess(data, method: report.compression)
                    summaries[i].measured = true
                }
            }
        }
        let shared = try sharedAssetSizes(method: report.compression, previous: writer.previous)
        // Layout stylesheets are shared by the pages that use the same primitives, so each is
        // measured once.
        var layoutSizes: [String: Int] = [:]
        for sheet in Set(summaries.compactMap(\.layoutStylesheet)) {
            layoutSizes[sheet.href] = ByteMeasure.compressedSizes([Data(sheet.css.utf8)], method: report.compression).sizes[0]
        }
        let routeByPath = Dictionary(planned.map { ($0.route.path, $0.route) }, uniquingKeysWith: { first, _ in first })
        for summary in summaries {
            guard let size = summary.compressedSize, let route = routeByPath[summary.path] else {
                report.unmeasuredPages += 1
                continue
            }
            if summary.measured { report.measuredPages += 1 } else { report.reusedMeasurements += 1 }
            var contributors = [RouteWeight.Contributor(kind: .html, name: summary.path, size: ByteSize(bytes: size), uncompressed: summary.uncompressed)]
            contributors += shared.contributors
            if let sheet = summary.layoutStylesheet, let size = layoutSizes[sheet.href] {
                contributors.append(RouteWeight.Contributor(kind: .css, name: String(sheet.href.dropFirst("/_skerry/".count)), size: ByteSize(bytes: size), uncompressed: sheet.css.utf8.count))
            }
            contributors += extensionContributors[summary.path] ?? []
            for preload in summary.preloads {
                let size = try preloadSize(preload.asset)
                contributors.append(RouteWeight.Contributor(kind: .other, name: preload.asset.source, size: ByteSize(bytes: size), uncompressed: size))
            }
            let weight = RouteWeight(path: summary.path, contributors: contributors)
            report.weights.append(weight)
            let budget = site.budgets.budget(for: route, shipping: contributors)
            let violations = weight.violations(of: budget)
            switch budget.severity {
            case .error: problems += violations
            case .warning: report.warnings += violations
            case .off: break
            }
        }

        // Generated files, such as feeds, once every page is known: their links are checked
        // like a page's.
        var generated: [(file: String, data: Data)] = []
        for file in site.generatedFiles {
            let output: GeneratedFile<Route>.Output
            do {
                output = try await file.generate(site)
            } catch {
                problems.append("generated file \(file.path) failed: \(error)")
                continue
            }
            problems += output.problems
            for route in output.links where site.rendering(of: route) == .prerender && !builtPaths.contains(route.path) {
                problems.append("\(file.path) links to \(route.path), which no page builds")
            }
            if SecretRegistry.leaks(in: String(decoding: output.data, as: UTF8.self)) > 0 {
                problems.append("\(file.path) contains the value of a Secret from Env; secrets must stay server-side")
            }
            generated.append((file.file, output.data))
        }
        if !problems.isEmpty { throw SiteBuildError(problems) }

        // Redirects: page redirects, route history and the site's own, one hop each.
        report.redirects = try HistoryCheck.flatten(pageRedirects + HistoryCheck.redirects(for: Route.self) + SiteRedirectCheck.redirects(for: site))
        var redirectFiles: Set<String> = []
        for redirect in report.redirects where !redirect.from.contains(":") {
            let segments = redirect.from.split(separator: "/").map(String.init)
            let file = (segments + ["index.html"]).joined(separator: "/")
            redirectFiles.insert(file)
            try writer.write(Data(redirectPage(to: redirect.to).utf8), to: file)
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
                    if redirectFiles.insert(file).inserted {
                        try writer.write(Data(redirectPage(to: target.path).utf8), to: file)
                    }
                    continue
                }
                if let (_, target) = site.siteRedirect(for: location.segments) {
                    let file = (location.segments + ["index.html"]).joined(separator: "/")
                    if redirectFiles.insert(file).inserted {
                        try writer.write(Data(redirectPage(to: target).utf8), to: file)
                    }
                    continue
                }
                report.warnings.append("\(path) was in the previous sitemap but no page, route history entry or redirect covers it; add a RouteChange")
            }
        }

        for (name, page) in [("404.html", notFound), ("500.html", errorPage)] {
            if SecretRegistry.leaks(in: page.html) > 0 { throw SiteBuildError(["\(name) contains the value of a Secret from Env"]) }
            if !page.contentModelProblems.isEmpty { throw SiteBuildError(page.contentModelProblems.map { "\(name): \($0)" }) }
            try writer.write(Data(page.html.utf8), to: name)
        }
        let layoutSheets = Set(summaries.compactMap(\.layoutStylesheet) + [notFound.layoutStylesheet, errorPage.layoutStylesheet].compactMap { $0 })
        for sheet in layoutSheets.sorted(by: { $0.href < $1.href }) {
            try writer.write(Data(sheet.css.utf8), to: String(sheet.href.dropFirst()))
        }

        for asset in site.allAssets {
            try writer.write(try asset.data(), to: String(asset.href.dropFirst()))
        }
        for file in Sitemap.files(for: sitemap, baseURL: site.baseURL) {
            try writer.write(Data(file.contents.utf8), to: file.name)
        }
        try writer.write(Data(site.robots.render(sitemapURL: site.baseURL + "/sitemap.xml", basePath: site.basePath, stage: site.stage).utf8), to: "robots.txt")
        if !site.basePath.isEmpty && !site.robots.rules.isEmpty {
            report.warnings.append("robots.txt only takes effect at the root of an origin; copy its rules into the robots.txt served at \(site.baseURL.dropLast(site.basePath.count))/robots.txt")
        }
        for (file, data) in generated {
            try writer.write(data, to: file)
        }
        // Fixed files go last, so they are checked against every other file the build writes,
        // including the host files written below.
        let collisions = FixedFileCheck.collisions(site.fixedFiles, with: writer.files + ["_headers", "_redirects", "_routes.json", Self.marker])
        if !collisions.isEmpty { throw SiteBuildError(collisions) }
        for file in site.fixedFiles {
            try writer.write(try file.asset.data(), to: file.relativePath)
        }
        report.pageHeaders = site.security.pageHeaders(stage: site.stage, target: .staticHost) + site.speculationHeaders
        if let rules = site.speculationFile, site.staticHeaders == .headersFile {
            try writer.write(Data(rules.json.utf8), to: String(rules.href.dropFirst()))
        }
        var lastModified: [String: Date] = [:]
        var cacheControl: [String: String] = [:]
        var isolation: [String: PageSecurity] = [:]
        for summary in summaries {
            lastModified[summary.path] = summary.lastModified
            cacheControl[summary.path] = summary.cacheControl
            if summary.security.isIsolated { isolation[summary.path] = summary.security }
        }
        switch site.staticHeaders {
        case .headersFile:
            try writer.write(Data(headersFile(pageHeaders: report.pageHeaders, lastModified: lastModified, cacheControl: cacheControl, isolation: isolation).utf8), to: "_headers")
        case .metaFallback:
            report.unappliedHeaders = site.security.unappliedWithoutHeaderFile(stage: site.stage)
            if site.speculation != nil { report.unappliedHeaders.append("Speculation-Rules (nothing is prefetched or prerendered)") }
        }
        try writer.write(Data(redirectsFile(report.redirects).utf8), to: "_redirects")

        report.removedFiles = try writer.removeStaleFiles()
        var index = DistIndex()
        index.basePath = site.basePath.isEmpty ? nil : site.basePath
        for summary in summaries {
            index.pages[summary.path] = DistIndex.Entry(
                etag: summary.etag, lastModified: summary.lastModified, cacheControl: summary.cacheControl,
                compressedSize: summary.compressedSize ?? summary.carriedSize,
                compressionMethod: (summary.compressedSize ?? summary.carriedSize) == nil ? nil : report.compression.rawValue
            )
        }
        index.assetSizes = shared.cache
        try writer.finish(index)
        report.files = writer.files
        report.unchangedFiles = writer.unchangedCount
        return report
    }

    /// Renders one route and writes its page. Runs concurrently with other routes.
    private func renderOne(
        _ route: Route, path: String, pageName: String, renderer: SiteRenderer<Route>,
        writer: OutputWriter, builtPaths: Set<String>, method: CompressionMethod
    ) async throws -> PageOutcome {
        let rendered: RenderResult
        do {
            rendered = try await renderer.render(route)
        } catch PageError.notFound {
            return .failure("\(path) (\(pageName)) threw PageError.notFound while prerendering")
        } catch PageError.unauthorized {
            return .failure("\(path) (\(pageName)) threw PageError.unauthorized; prerendered pages cannot depend on a request")
        } catch PageError.forbidden {
            return .failure("\(path) (\(pageName)) threw PageError.forbidden; prerendered pages cannot depend on a request")
        } catch {
            return .failure("\(path) (\(pageName)) failed: \(error)")
        }
        guard case .page(let page) = rendered else {
            if case .redirect(let location, let permanent) = rendered {
                return .redirect(Redirect(from: path, to: location, permanent: permanent))
            }
            return .failure("\(path) produced no page")
        }
        let html = Data(page.html.utf8)
        let etag = DistIndex.etag(for: html)
        let file = filePath(for: route)
        try writer.write(html, to: file, etag: etag)

        let security = site.page(route).security
        var summary = PageSummary(
            path: path, file: file, etag: etag, uncompressed: html.count,
            lastModified: page.lastModified, cacheControl: page.cacheControl, noindex: page.noindex, security: security
        )
        if security.isIsolated && site.security.allowsPopups {
            summary.problems.append("\(path) is cross-origin isolated, which needs COOP same-origin, but the site's policy allows popups")
        }
        summary.problems += page.contentModelProblems.map { "\(path): \($0)" }
        summary.warnings = page.warnings.map { "\(path): \($0)" }
        summary.layoutStylesheet = page.layoutStylesheet
        if SecretRegistry.leaks(in: page.html) > 0 {
            summary.problems.append("\(path) contains the value of a Secret from Env; secrets must stay server-side")
        }
        for duplicate in Dictionary(grouping: page.anchors, by: { $0 }).filter({ $0.value.count > 1 }).keys.sorted() {
            summary.problems.append("\(path) has more than one heading with id \(duplicate)")
        }
        if page.noindex && site.robots.blocksAllCrawlers(path) {
            summary.problems.append("\(path) is noindex but robots.txt disallows it, so crawlers never see the noindex")
        }
        summary.anchors = page.anchors
        summary.fragmentLinks = page.fragmentLinks
        summary.records = page.records
        summary.preloads = page.preloads
        summary.linkedPrerenderPaths = page.links.compactMap { ($0 as? Route).flatMap { site.rendering(of: $0) == .prerender ? $0.path : nil } }

        // Budget measurement: skipped when the route's budget is off, reused when the
        // previous build measured the same bytes the same way, else measured now (in
        // process) or queued for the brotli binary.
        let cached: Int? = {
            guard let previous = writer.previous.pages[path], previous.etag == etag,
                  previous.compressionMethod == method.rawValue else { return nil }
            return previous.compressedSize
        }()
        summary.carriedSize = cached
        if site.budgets.budget(for: route).severity != .off {
            if let size = cached {
                summary.compressedSize = size
            } else if method.usesBrotliBinary {
                summary.needsBinaryMeasurement = true
            } else {
                summary.compressedSize = ByteMeasure.inProcess(html, method: method)
                summary.measured = true
            }
        }
        return .page(summary)
    }

    func filePath(for route: Route) -> String {
        (route.location.segments + ["index.html"]).joined(separator: "/")
    }

    /// The site-wide assets every page loads (stylesheets and favicon), measured once and
    /// cached by content hash. Per-page assets arrive with Image and islands.
    private func sharedAssetSizes(method: CompressionMethod, previous: DistIndex) throws -> (contributors: [RouteWeight.Contributor], cache: [String: Int]) {
        let shared = site.allStylesheets + (site.favicon.map { [$0] } ?? [])
        var cache: [String: Int] = [:]
        var contributors: [RouteWeight.Contributor] = []
        for asset in shared {
            let data = try asset.data()
            let key = method.rawValue + ":" + asset.contentHash
            let size = previous.assetSizes?[key] ?? ByteMeasure.compressedSizes([data], method: method).sizes[0]
            cache[key] = size
            let kind: RouteWeight.Kind = asset == site.favicon ? .other : ByteMeasure.contentKind(of: asset)
            contributors.append(RouteWeight.Contributor(kind: kind, name: asset.source, size: ByteSize(bytes: size), uncompressed: data.count))
        }
        return (contributors, cache)
    }

    /// A preloaded file's size; preloads are already compressed (fonts), so bytes on disk.
    private func preloadSize(_ asset: PublicAsset) throws -> Int {
        try asset.data().count
    }

    private func redirectPage(to location: String) -> String {
        let target = location.hasPrefix("/") ? site.baseURL + location : location
        let escaped = target.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;")
        return "<!DOCTYPE html><html lang=\"\(site.language)\"><head><meta charset=\"utf-8\"><title>Redirecting</title><meta http-equiv=\"refresh\" content=\"0; url=\(escaped)\"><link rel=\"canonical\" href=\"\(escaped)\"><meta name=\"robots\" content=\"noindex\"></head><body><a href=\"\(escaped)\">\(escaped)</a></body></html>"
    }

    private func headersFile(pageHeaders: [(String, String)], lastModified: [String: Date], cacheControl: [String: String], isolation: [String: PageSecurity]) -> String {
        var out = "# Netlify / Cloudflare Pages header rules, generated by Skerry.\n\(site.href("/*"))\n"
        for (name, value) in pageHeaders { out += "  \(name): \(value)\n" }
        out += "\n\(site.href("/_skerry/*"))\n"
        for (name, value) in site.security.assetHeaders(stage: site.stage) { out += "  \(name): \(value)\n" }
        if let rules = site.speculationFile {
            out += "\n\(site.href(rules.href))\n  Content-Type: \(SpeculationFile.contentType)\n"
        }
        for file in site.fixedFiles {
            out += "\n\(site.href(file.path))\n  Content-Type: \(file.contentType)\n  Cache-Control: \(FixedFile.cacheControl)\n"
        }
        // Cache-Control is set per page rather than on /*, since hosts combine the values
        // of every matching rule. Hosts add ETags themselves; Last-Modified comes from each
        // page's content date.
        for (path, value) in cacheControl.sorted(by: { $0.key < $1.key }) {
            out += "\n\(site.href(path))\n  Cache-Control: \(value)\n"
            if let date = lastModified[path] { out += "  Last-Modified: \(HTTPDate.string(date))\n" }
            if let security = isolation[path] {
                for (name, value) in site.security.isolationHeaders(security, target: .staticHost) { out += "  \(name): \(value)\n" }
            }
        }
        return out
    }

    private func redirectsFile(_ redirects: [Redirect]) -> String {
        var out = "# Netlify / Cloudflare Pages redirects, generated by Skerry from route history and Site(redirects:).\n"
        for redirect in redirects {
            let to = redirect.to.hasPrefix("/") ? site.href(redirect.to) : redirect.to
            out += "\(site.href(redirect.from)) \(to) \(redirect.permanent ? 308 : 307)\n"
        }
        return out
    }
}

// MARK: - Sitemap

struct SitemapEntry: Sendable {
    let url: String
    let lastModified: Date?
    /// Absolute image URLs for `image:image`.
    var images: [String] = []
    /// Videos, with absolute URLs.
    var videos: [VideoListing] = []
}

enum Sitemap {
    /// Google's limits for one sitemap file.
    static let maxURLs = 50_000
    static let maxBytes = 50 * 1024 * 1024

    static let urlsetHeader = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n"
    /// The header when any page lists images, declaring Google's image namespace.
    static let urlsetImageHeader = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\" xmlns:image=\"http://www.google.com/schemas/sitemap-image/1.1\">\n"
    static let videoNamespace = " xmlns:video=\"http://www.google.com/schemas/sitemap-video/1.1\""
    static let urlsetFooter = "</urlset>\n"

    /// One `sitemap.xml`, or, past 50,000 URLs or 50 MB uncompressed, a sitemap index plus
    /// numbered sitemaps that each stay under both limits.
    static func files(for entries: [SitemapEntry], baseURL: String, maxURLs: Int = maxURLs, maxBytes: Int = maxBytes) -> [(name: String, contents: String)] {
        let sorted = entries.sorted { $0.url < $1.url }
        var urlsetHeader = entries.contains { !$0.images.isEmpty } ? urlsetImageHeader : urlsetHeader
        if entries.contains(where: { !$0.videos.isEmpty }) { urlsetHeader = urlsetHeader.replacingOccurrences(of: "<urlset", with: "<urlset" + videoNamespace) }
        let overhead = urlsetHeader.utf8.count + urlsetFooter.utf8.count
        var chunks: [[String]] = [[]]
        var chunkBytes = overhead
        for entry in sorted {
            let line = urlLine(entry)
            if !chunks[chunks.count - 1].isEmpty && (chunks[chunks.count - 1].count >= maxURLs || chunkBytes + line.utf8.count > maxBytes) {
                chunks.append([])
                chunkBytes = overhead
            }
            chunks[chunks.count - 1].append(line)
            chunkBytes += line.utf8.count
        }
        if chunks.count == 1 {
            return [("sitemap.xml", urlsetHeader + chunks[0].joined() + urlsetFooter)]
        }
        var files: [(String, String)] = []
        var index = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<sitemapindex xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">\n"
        for (number, lines) in chunks.enumerated() {
            let name = "sitemap-\(number + 1).xml"
            files.append((name, urlsetHeader + lines.joined() + urlsetFooter))
            index += "  <sitemap><loc>\(xmlEscape(baseURL + "/" + name))</loc></sitemap>\n"
        }
        index += "</sitemapindex>\n"
        return [("sitemap.xml", index)] + files
    }

    private static func urlLine(_ entry: SitemapEntry) -> String {
        var out = "  <url><loc>\(xmlEscape(entry.url))</loc>"
        if let date = entry.lastModified { out += "<lastmod>\(ISODate.day(date))</lastmod>" }
        for image in entry.images { out += "<image:image><image:loc>\(xmlEscape(image))</image:loc></image:image>" }
        for video in entry.videos {
            out += "<video:video><video:thumbnail_loc>\(xmlEscape(video.thumbnailPath))</video:thumbnail_loc><video:title>\(xmlEscape(video.title))</video:title>"
            out += "<video:description>\(xmlEscape(video.description))</video:description><video:content_loc>\(xmlEscape(video.path))</video:content_loc>"
            if let duration = video.duration { out += "<video:duration>\(duration)</video:duration>" }
            out += "<video:publication_date>\(ISODate.timestamp(video.uploaded))</video:publication_date></video:video>"
        }
        return out + "</url>\n"
    }

    static func xmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

