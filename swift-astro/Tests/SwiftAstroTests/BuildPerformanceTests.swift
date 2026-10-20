import Foundation
import Testing
@testable import SwiftAstro
import SwiftAstroTesting

// Fixes from benchmarks/RESULTS.md, "swift-astro gaps".

@Suite("Brotli measurement scales past 4,096 files (gap 1)")
struct ManyBlobTests {
    @Test func measuresMoreThan4096Blobs() {
        let blobs = (0..<5_000).map { Data("<p>page \($0) of the benchmark, with some repeated text text text</p>".utf8) }
        let (sizes, method) = ByteMeasure.compressedSizes(blobs)
        #expect(sizes.count == 5_000)
        #expect(sizes.allSatisfy { $0 > 0 })
        #expect(method == ByteMeasure.fallbackMethod)  // the in-process estimate
        if ByteMeasure.brotliExecutable != nil {
            let exact = ByteMeasure.compressedSizes(blobs, method: .brotliBinary)
            #expect(exact.method == .brotliBinary && exact.sizes.count == 5_000)
        }
    }

    @Test func buildsMoreThan4096Pages() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await ManyPage.$count.withValue(4_200) {
            try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        }
        #expect(report.pages.count == 4_201)
        #expect(report.weights.count == 4_201)
        #expect(report.compression == ByteMeasure.defaultMethod)
    }
}

struct ManyPage: PrerenderedPage {
    @TaskLocal static var count = 20
    let id: String
    var meta: PageMeta<TestRoute> { PageMeta(title: "Item \(id)", description: "d", schema: .article(headline: id, published: Date(timeIntervalSince1970: 1_790_000_000))) }
    var content: some HTML {
        Article {
            Heading("Item \(id)")
            Time(Date(timeIntervalSince1970: 1_790_000_000))
            p { "Body of item \(id)." }
        }
    }
    /// `count` item pages plus the home page the test layout links to.
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] + (0..<count).map { .item(id: String($0)) } }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) throws -> ManyPage {
        switch route {
        case .home: return ManyPage(id: "home")
        case .item(let id): return ManyPage(id: id)
        default: throw PageError.notFound
        }
    }
}

func manySite(budgets: Budgets<TestRoute> = .standard) -> Site<TestRoute> {
    Site(
        name: "Many", url: "https://many.example", publisher: .organization(name: "M"),
        pages: [ManyPage.self], page: { _ in ManyPage.self },
        layout: TestLayout(), notFound: TestStatus(), budgets: budgets
    )
}

@Suite("Budget pass cost (gap 2)")
struct BudgetCostTests {
    @Test func budgetsOffSkipsMeasurement() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: manySite(budgets: Budgets(default: Budget(severity: .off))), outputDirectory: out).build()
        #expect(report.measuredPages == 0 && report.reusedMeasurements == 0)
        #expect(report.unmeasuredPages == 21)
        #expect(report.weights.isEmpty)
    }

    @Test func perRouteOffSkipsOnlyThatRoute() async throws {
        let budgets = Budgets<TestRoute>(overrides: [.route(.item(id: "3"), severity: .off, reason: "Archive page")])
        let report = try await StaticBuilder(site: manySite(budgets: budgets), outputDirectory: scratch()).build()
        #expect(report.unmeasuredPages == 1 && report.measuredPages == 20)
        #expect(!report.weights.contains { $0.path == "/items/3/" })
    }

    @Test func aBudgetsOffBuildKeepsTheCache() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        try await StaticBuilder(site: manySite(budgets: Budgets(default: Budget(severity: .off))), outputDirectory: out).build()
        let third = try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        #expect(third.measuredPages == 0 && third.reusedMeasurements == 21)
    }

    @Test func exactMeasurementIsAnOptIn() async throws {
        let estimate = try await StaticBuilder(site: manySite(), outputDirectory: scratch()).build()
        let exact = try await StaticBuilder(site: manySite(budgets: Budgets(measurement: .exact)), outputDirectory: scratch()).build()
        guard ByteMeasure.brotliExecutable != nil else { return }
        #expect(estimate.compression == ByteMeasure.fallbackMethod && exact.compression == .brotliBinary)
        #expect(estimate.compression.rawValue.contains("an estimate"))
        #expect(!exact.compression.rawValue.contains("estimate"))
        let a = estimate.weights.map(\.html.bytes).reduce(0, +), b = exact.weights.map(\.html.bytes).reduce(0, +)
        #expect(a >= b, "the estimate should not understate sizes")
    }

    @Test func unchangedPagesReuseTheirMeasurement() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let first = try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        #expect(first.measuredPages == 21)
        let second = try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        #expect(second.measuredPages == 0 && second.reusedMeasurements == 21)
        #expect(second.weights.map(\.html) == first.weights.map(\.html))
        #expect(second.compression == first.compression)
    }
}

@Suite("Date formatting (gap 4)")
struct DateFormattingTests {
    @Test(arguments: [
        (0.0, "1970-01-01", "1970-01-01T00:00:00Z", "Thu, 01 Jan 1970 00:00:00 GMT"),
        (1_791_968_400.0, "2026-10-14", "2026-10-14T09:00:00Z", "Wed, 14 Oct 2026 09:00:00 GMT"),
        (951_782_399.5, "2000-02-28", "2000-02-28T23:59:59Z", "Mon, 28 Feb 2000 23:59:59 GMT"),
    ])
    func handFormattedDates(seconds: Double, day: String, timestamp: String, http: String) {
        let date = Date(timeIntervalSince1970: seconds)
        #expect(ISODate.day(date) == day)
        #expect(ISODate.timestamp(date) == timestamp)
        #expect(HTTPDate.string(date) == http)
        #expect(HTTPDate.parse(http) == Date(timeIntervalSince1970: seconds.rounded(.down)))
        let reference = ISO8601DateFormatter()
        #expect(reference.string(from: date) == timestamp)
    }

    @Test func displayIsCachedAndThreadSafe() async {
        let date = Date(timeIntervalSince1970: 1_791_968_400)
        let results = await withTaskGroup(of: String.self) { group in
            for i in 0..<200 { group.addTask { ISODate.display(date, language: i.isMultiple(of: 2) ? "en-US" : "fr", includeTime: false) } }
            return await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        #expect(results == ["October 14, 2026", "14 octobre 2026"])
    }
}

@Suite("Build pipeline (gaps 3 and 5)")
struct PipelineTests {
    func files(in dir: URL) -> [String: Data] {
        var result: [String: Data] = [:]
        let base = dir.resolvingSymlinksInPath().path + "/"
        let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let path = url.resolvingSymlinksInPath().path
            result[path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path] = try? Data(contentsOf: url)
        }
        return result
    }

    @Test func outputIsTheSameAtAnyConcurrency() async throws {
        let serial = scratch(), parallel = scratch()
        defer { try? FileManager.default.removeItem(at: serial); try? FileManager.default.removeItem(at: parallel) }
        var one = StaticBuilder(site: manySite(), outputDirectory: serial)
        one.concurrency = 1
        var many = StaticBuilder(site: manySite(), outputDirectory: parallel)
        many.concurrency = 16
        let a = try await one.build(), b = try await many.build()
        #expect(a.pages == b.pages && a.files == b.files)
        let (x, y) = (files(in: serial), files(in: parallel))
        #expect(Set(x.keys) == Set(y.keys))
        let differing = x.keys.filter { x[$0] != y[$0] }.sorted()
        #expect(differing.isEmpty, "differing files: \(differing)")
    }

    @Test func unchangedFilesAreNotRewritten() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        let first = try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        let page = out.appending(path: "items/3/index.html")
        let before = try FileManager.default.attributesOfItem(atPath: page.path)[.modificationDate] as? Date
        try await Task.sleep(for: .milliseconds(20))
        let second = try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        let after = try FileManager.default.attributesOfItem(atPath: page.path)[.modificationDate] as? Date
        #expect(before == after)
        #expect(second.unchangedFiles == first.files.count)
        #expect(second.files == first.files)
    }

    @Test func staleFilesAreRemovedAndOthersKept() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        let shrunk = try await ManyPage.$count.withValue(18) {
            try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        }
        #expect(shrunk.removedFiles == ["items/18/index.html", "items/19/index.html"])
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "items/19").path))
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "items/17/index.html").path))
    }

    @Test func failedBuildLeavesTheIndexIncomplete() async throws {
        let out = scratch()
        defer { try? FileManager.default.removeItem(at: out) }
        try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        _ = try SiteServer(site: manySite(), prebuilt: out)
        let tight = Budgets<TestRoute>(default: Budget(html: ByteSize(bytes: 1)))
        await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: manySite(budgets: tight), outputDirectory: out).build()
        }
        #expect(throws: SiteBuildError.self) { try SiteServer(site: manySite(), prebuilt: out) }
        try await StaticBuilder(site: manySite(), outputDirectory: out).build()
        _ = try SiteServer(site: manySite(), prebuilt: out)
    }
}
