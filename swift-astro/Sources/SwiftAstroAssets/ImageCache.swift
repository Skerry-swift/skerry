import Foundation
import SwiftAstro

/// Encoded image variants on disk, keyed by file name. A variant's name comes from its
/// source's content hash and its settings, so a cached file is reused until the image or
/// the settings change. Files are kept per encoder identity, since another libvips version
/// may write other bytes for the same name.
///
/// The cache lives outside `dist/`, in `.swift-astro-build/images/` in the working
/// directory by default, so deleting the output does not throw away encoding work.
public struct ImageCache: Sendable {
    public let directory: URL
    public let encoder: any ImageEncoder

    public init(directory: URL = ImageCache.defaultDirectory, encoder: any ImageEncoder) {
        self.directory = directory
        self.encoder = encoder
    }

    public static var defaultDirectory: URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: ".swift-astro-build/images", directoryHint: .isDirectory)
    }

    var encoderDirectory: URL {
        let safe = encoder.identity.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? $0 : "_" }
        return directory.appending(path: String(safe), directoryHint: .isDirectory)
    }

    public func file(for variant: ImageVariant) -> URL {
        encoderDirectory.appending(path: variant.fileName)
    }

    /// Encodes every variant missing from the cache, one source width per task and up to
    /// `concurrency` tasks at once. Returns how many files were encoded and reused; throws
    /// with every failure listed.
    @discardableResult
    public func prepare(_ variants: [ImageVariant], concurrency: Int = ProcessInfo.processInfo.activeProcessorCount) async throws -> (encoded: Int, reused: Int) {
        let fm = FileManager.default
        try fm.createDirectory(at: encoderDirectory, withIntermediateDirectories: true)
        // Tens of thousands of encoded images are not worth indexing; on macOS, Spotlight and
        // media analysis spent hours on the benchmark's cache without this marker.
        let marker = directory.appending(path: ".metadata_never_index")
        if !fm.fileExists(atPath: marker.path) { fm.createFile(atPath: marker.path, contents: Data()) }
        var seen: Set<String> = []
        var jobs: [String: (asset: ImageAsset, width: Int, variants: [ImageVariant])] = [:]
        var order: [String] = []
        var reused = 0
        for variant in variants where seen.insert(variant.fileName).inserted {
            if fm.fileExists(atPath: file(for: variant).path) { reused += 1; continue }
            let key = "\(variant.asset.contentHash):\(variant.width)"
            if jobs[key] == nil { jobs[key] = (variant.asset, variant.width, []); order.append(key) }
            jobs[key]!.variants.append(variant)
        }
        let work = order.map { jobs[$0]! }
        var failures: [String] = []
        var encoded = 0
        let cache = self
        try await withThrowingTaskGroup(of: (Int, String?).self) { group in
            var next = 0
            func add() {
                let job = work[next]
                group.addTask { cache.encode(job.asset, width: job.width, variants: job.variants) }
                next += 1
            }
            while next < min(max(1, concurrency), work.count) { add() }
            while let (count, failure) = try await group.next() {
                encoded += count
                if let failure { failures.append(failure) }
                if next < work.count { add() }
            }
        }
        if !failures.isEmpty { throw SiteBuildError(failures.sorted()) }
        return (encoded, reused)
    }

    /// Encodes one width of one source into temporary files, then moves each into place,
    /// so an interrupted build never leaves a partial file under a cached name.
    func encode(_ asset: ImageAsset, width: Int, variants: [ImageVariant]) -> (Int, String?) {
        guard let source = asset.url else { return (0, "Assets/\(asset.source) is missing from the resource bundle") }
        let token = UUID().uuidString.prefix(8)
        let outputs = variants.map { variant in
            ImageOutput(format: variant.format, quality: variant.quality, effort: variant.effort,
                        file: encoderDirectory.appending(path: ".\(token)-\(variant.fileName)"))
        }
        do {
            try encoder.encode(source: source, width: width, outputs: outputs)
            for (output, variant) in zip(outputs, variants) {
                // rename(2) replaces atomically, so concurrent builds never see half a file.
                guard rename(output.file.path, file(for: variant).path) == 0 else {
                    throw SiteBuildError(["could not move \(output.file.lastPathComponent) into the cache (errno \(errno))"])
                }
            }
            return (variants.count, nil)
        } catch {
            for output in outputs { try? FileManager.default.removeItem(at: output.file) }
            return (0, "Assets/\(asset.source) at \(width)px: \(error)")
        }
    }
}
