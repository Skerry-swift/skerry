import CZlib
import Foundation
import Synchronization
#if canImport(Compression)
import Compression
#endif

/// Error, warning or off: the same severities the accessibility checks use.
public enum Severity: String, Sendable {
    case error
    case warning
    case off
}

public struct ByteSize: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let bytes: Int

    public init(bytes: Int) { self.bytes = bytes }
    public static func mb(_ megabytes: Double) -> Self { ByteSize(bytes: Int(megabytes * 1024 * 1024)) }
    public static func kb(_ kilobytes: Double) -> Self { ByteSize(bytes: Int(kilobytes * 1024)) }
    public static func < (a: Self, b: Self) -> Bool { a.bytes < b.bytes }

    public var description: String {
        bytes < 1024 ? "\(bytes) B" : String(format: "%.1f KB", Double(bytes) / 1024)
    }
}

/// Per-route limits on what a page ships (DESIGN.md, Budgets). Sizes are compressed bytes
/// on the critical path; zero JavaScript and zero Wasm are the defaults.
public struct Budget: Sendable {
    public var html: ByteSize
    public var css: ByteSize
    public var js: ByteSize
    public var wasm: ByteSize
    /// Above-the-fold images. Lazy images count toward `RouteWeight.lazyImages` instead.
    public var images: ByteSize
    public var requests: Int
    public var severity: Severity

    public init(html: ByteSize = .kb(60), css: ByteSize = .kb(30), js: ByteSize = .kb(0), wasm: ByteSize = .kb(0),
                images: ByteSize = .kb(500), requests: Int = 20, severity: Severity = .error) {
        self.html = html
        self.css = css
        self.js = js
        self.wasm = wasm
        self.images = images
        self.requests = requests
        self.severity = severity
    }
}

/// How sizes are measured where the `brotli` binary is installed.
public enum BudgetMeasurement: Sendable {
    /// Measured inside each page's render task, with no extra processes or files: brotli
    /// level 2 from Apple's Compression framework on Apple platforms, zlib level 6 on
    /// Linux. Both come out larger than precompressed `brotli -q 11` files, so budgets err
    /// on the safe side, and the report labels the numbers as an estimate.
    case estimate
    /// `brotli -q 11` through the `brotli` binary, the way static hosts precompress. Slow
    /// on large sites; falls back to the estimate when the binary is missing.
    case exact
}


public struct Budgets<Route: Routable>: Sendable {
    /// Raises limits for one route. A reason is required, as for accessibility overrides.
    public struct Override: Sendable {
        let route: Route
        let apply: @Sendable (inout Budget) -> Void
        /// The JS limit this override sets, if it sets one.
        let js: ByteSize?
        /// The Wasm limit this override sets, if it sets one.
        let wasm: ByteSize?
        public let reason: String

        public static func route(
            _ route: Route, html: ByteSize? = nil, css: ByteSize? = nil, js: ByteSize? = nil, wasm: ByteSize? = nil,
            images: ByteSize? = nil, requests: Int? = nil, severity: Severity? = nil, reason: String
        ) -> Self {
            precondition(!reason.trimmingCharacters(in: .whitespaces).isEmpty, "A budget override needs a reason")
            return Override(route: route, apply: { budget in
                if let html { budget.html = html }
                if let css { budget.css = css }
                if let js { budget.js = js }
                if let wasm { budget.wasm = wasm }
                if let images { budget.images = images }
                if let requests { budget.requests = requests }
                if let severity { budget.severity = severity }
            }, js: js, wasm: wasm, reason: reason)
        }
    }

    public typealias Measurement = BudgetMeasurement

    public var `default`: Budget
    public var overrides: [Override]
    public var measurement: Measurement

    public init(default: Budget = Budget(), overrides: [Override] = [], measurement: Measurement = .estimate) {
        self.default = `default`
        self.overrides = overrides
        self.measurement = measurement
    }

    public static var standard: Self { Budgets() }

    func budget(for route: Route) -> Budget {
        var budget = self.default
        for override in overrides where override.route == route { override.apply(&budget) }
        return budget
    }

    /// The limits a page is held to. What the framework adds for a feature the page asked
    /// for, such as an island's loader and module, raises them by its own size; a route that
    /// sets `js:` or `wasm:` itself has said what it may ship in all.
    func budget(for route: Route, shipping contributors: [RouteWeight.Contributor]) -> Budget {
        var budget = budget(for: route)
        let own = overrides.filter { $0.route == route }
        let added = contributors.filter(\.raisesBudget)
        if !own.contains(where: { $0.js != nil }) {
            budget.js = ByteSize(bytes: added.filter { $0.kind == .js }.reduce(budget.js.bytes) { $0 + $1.size.bytes })
        }
        if !own.contains(where: { $0.wasm != nil }) {
            budget.wasm = ByteSize(bytes: added.filter { $0.kind == .wasm }.reduce(budget.wasm.bytes) { $0 + $1.size.bytes })
        }
        return budget
    }

    /// Why a route's inline framework scripts, such as the form enhancer, break its JS
    /// budget. They raise the default budget by their own size, so a page with a form needs
    /// no override; a route that sets `js:` itself has said what it may ship in all.
    func scriptProblem(for route: Route, scripts: [RouteWeight.Contributor]) -> String? {
        guard !scripts.isEmpty, budget(for: route).severity != .off,
              let limit = overrides.last(where: { $0.route == route && $0.js != nil })?.js else { return nil }
        let size = ByteSize(bytes: scripts.reduce(0) { $0 + $1.size.bytes })
        guard size > limit else { return nil }
        return "\(route.path) ships \(size) of JS (\(scripts.map(\.name).joined(separator: ", "))), over its \(limit) budget"
    }
}

/// What one route ships, measured by the static build.
public struct RouteWeight: Sendable {
    public struct Contributor: Sendable {
        public let kind: Kind
        public let name: String
        public let size: ByteSize
        public let uncompressed: Int
        /// Whether the default budget grows by this size; see `Budgets.budget(for:shipping:)`.
        package var raisesBudget = false

        public init(kind: Kind, name: String, size: ByteSize, uncompressed: Int) {
            self.kind = kind
            self.name = name
            self.size = size
            self.uncompressed = uncompressed
        }
    }

    public enum Kind: String, Sendable {
        case html, css, js, wasm, image, lazyImage = "lazy image", other
    }

    public let path: String
    public let contributors: [Contributor]

    func total(_ kind: Kind) -> ByteSize {
        ByteSize(bytes: contributors.filter { $0.kind == kind }.reduce(0) { $0 + $1.size.bytes })
    }

    public var html: ByteSize { total(.html) }
    public var css: ByteSize { total(.css) }
    public var js: ByteSize { total(.js) }
    public var wasm: ByteSize { total(.wasm) }
    public var images: ByteSize { total(.image) }
    public var lazyImages: ByteSize { total(.lazyImage) }
    /// Every critical-path fetch, the document included.
    public var requests: Int { contributors.filter { $0.kind != .lazyImage }.count }

    /// Largest first.
    public var largest: [Contributor] { contributors.sorted { $0.size > $1.size } }

    /// Checks the weight against a budget and returns `(severity, message)` pairs.
    func violations(of budget: Budget) -> [String] {
        guard budget.severity != .off else { return [] }
        var problems: [String] = []
        let checks: [(String, ByteSize, ByteSize)] = [
            ("HTML", html, budget.html), ("CSS", css, budget.css), ("JS", js, budget.js),
            ("Wasm", wasm, budget.wasm), ("images", images, budget.images),
        ]
        for (label, actual, limit) in checks where actual > limit {
            problems.append("\(path) ships \(actual) of \(label), over its \(limit) budget")
        }
        if requests > budget.requests {
            problems.append("\(path) makes \(requests) critical-path requests, over its budget of \(budget.requests)")
        }
        return problems
    }
}

/// How the build measured compressed sizes.
public enum CompressionMethod: String, Sendable {
    /// `brotli -q 11`, the way static hosts precompress files: `Budgets(measurement: .exact)`
    /// with a `brotli` binary on `PATH`.
    case brotliBinary = "brotli -q 11 (brotli binary)"
    /// The default estimate on Apple platforms: Apple's Compression framework, which only
    /// encodes brotli at level 2 and so overstates sizes.
    case appleBrotli = "brotli level 2 in process (Apple Compression framework), an estimate: precompressed -q 11 files are smaller"
    /// The default estimate on Linux: system zlib at level 6. Larger than brotli by
    /// roughly 15-25% on HTML.
    case zlib = "zlib level 6 in process, an estimate: brotli files are smaller"
}

package enum ByteMeasure {
    /// The default estimate of one blob's compressed size, for extensions' build steps.
    package static func estimate(_ data: Data) -> Int {
        inProcess(data, method: fallbackMethod)
    }

    /// Compressed size of each blob, all in one pass so the brotli binary runs once.
    static func compressedSizes(_ blobs: [Data], method preferred: CompressionMethod? = nil) -> (sizes: [Int], method: CompressionMethod) {
        let method = preferred ?? defaultMethod
        switch method {
        case .brotliBinary:
            if let sizes = brotliBinary(blobs: blobs, quality: 11) { return (sizes, method) }
            return compressedSizes(blobs, method: fallbackMethod)
        case .appleBrotli, .zlib:
            #if !canImport(Compression)
            if method == .appleBrotli { return compressedSizes(blobs, method: .zlib) }
            #endif
            var sizes = [Int](repeating: 0, count: blobs.count)
            sizes.withUnsafeMutableBufferPointer { out in
                let buffer = UncheckedSendable(out)
                DispatchQueue.concurrentPerform(iterations: blobs.count) { i in
                    buffer.value[i] = inProcess(blobs[i], method: method)
                }
            }
            return (sizes, method)
        }
    }

    /// One blob, in this process: Apple brotli or zlib. Safe to call from any thread.
    static func inProcess(_ data: Data, method: CompressionMethod) -> Int {
        switch method {
        case .appleBrotli:
            #if canImport(Compression)
            return appleBrotli(data)
            #else
            return zlib(data)
            #endif
        case .zlib, .brotliBinary:
            return zlib(data)
        }
    }

    /// The default: the in-process estimate.
    static var defaultMethod: CompressionMethod {
        method(for: .estimate)
    }

    static func method(for measurement: BudgetMeasurement) -> CompressionMethod {
        measurement == .exact && brotliExecutable != nil ? .brotliBinary : fallbackMethod
    }

    static var fallbackMethod: CompressionMethod {
        #if canImport(Compression)
        .appleBrotli
        #else
        .zlib
        #endif
    }

    static let brotliExecutable: URL? = {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        for dir in path.split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin"] {
            let url = URL(fileURLWithPath: dir).appending(path: "brotli")
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }()

    /// Files per brotli process. `Process` rejects more than 4,096 arguments.
    static let brotliBatchSize = 500

    private static func brotliBinary(blobs: [Data], quality: Int) -> [Int]? {
        let dir = FileManager.default.temporaryDirectory.appending(path: "skerry-brotli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let files = blobs.indices.map { dir.appending(path: "f\($0)") }
            for (blob, file) in zip(blobs, files) { try blob.write(to: file) }
            return brotliBinary(staged: files, quality: quality)
        } catch {
            return nil
        }
    }

    /// Measures files already on disk (the build's output): each is hard-linked into a
    /// scratch directory, so brotli's `.br` files never land in the output.
    static func brotliSizes(ofFiles files: [URL], quality: Int) -> [Int]? {
        let dir = FileManager.default.temporaryDirectory.appending(path: "skerry-brotli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let staged = files.indices.map { dir.appending(path: "f\($0)") }
            for (file, link) in zip(files, staged) {
                do { try FileManager.default.linkItem(at: file, to: link) } catch { try FileManager.default.copyItem(at: file, to: link) }
            }
            return brotliBinary(staged: staged, quality: quality)
        } catch {
            return nil
        }
    }

    /// Runs `brotli -q <quality>` over staged files in batches, several batches at a time.
    private static func brotliBinary(staged files: [URL], quality: Int) -> [Int]? {
        guard let executable = brotliExecutable else { return nil }
        let batches = stride(from: 0, to: files.count, by: brotliBatchSize).map { Array(files[$0..<min(files.count, $0 + brotliBatchSize)]) }
        let failed = Mutex(false)
        DispatchQueue.concurrentPerform(iterations: batches.count) { b in
            let process = Process()
            process.executableURL = executable
            process.arguments = ["-q", String(quality), "-k", "-f", "--"] + batches[b].map(\.path)
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 { failed.withLock { $0 = true } }
            } catch {
                failed.withLock { $0 = true }
            }
        }
        if failed.withLock({ $0 }) { return nil }
        return try? files.map { file in
            try FileManager.default.attributesOfItem(atPath: file.path + ".br")[.size] as? Int ?? 0
        }
    }

    #if canImport(Compression)
    private static func appleBrotli(_ data: Data) -> Int {
        guard !data.isEmpty else { return 0 }
        let capacity = data.count + 1024
        var destination = [UInt8](repeating: 0, count: capacity)
        let written = data.withUnsafeBytes { source in
            compression_encode_buffer(&destination, capacity, source.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_BROTLI)
        }
        return written == 0 ? data.count : written
    }
    #endif

    private static func zlib(_ data: Data) -> Int {
        var length = compressBound(uLong(data.count))
        var destination = [UInt8](repeating: 0, count: Int(length))
        let status = data.withUnsafeBytes { source in
            compress2(&destination, &length, source.bindMemory(to: UInt8.self).baseAddress, uLong(data.count), 6)
        }
        return status == Z_OK ? Int(length) : data.count
    }

    static func contentKind(of asset: PublicAsset) -> RouteWeight.Kind {
        switch (asset.source as NSString).pathExtension.lowercased() {
        case "css": .css
        case "js", "mjs": .js
        case "wasm": .wasm
        case "png", "jpg", "jpeg", "webp", "avif", "gif", "svg", "ico": .image
        default: .other
        }
    }
}

/// Lets `concurrentPerform` write disjoint slots of one buffer.
struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

extension CompressionMethod {
    var brotliQuality: Int { 11 }
    var usesBrotliBinary: Bool { self == .brotliBinary }
}

