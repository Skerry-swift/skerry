import Foundation
import Synchronization
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Writes the static build's files as they are produced, skipping files whose contents
/// have not changed, and removes files the previous build wrote that this one did not.
final class OutputWriter: BuildOutput {
    let directory: URL
    let previous: DistIndex
    private let createdDirectories = Mutex<Set<String>>([])
    private let written = Mutex<Set<String>>([])
    private let counts = Mutex<(written: Int, unchanged: Int)>((0, 0))

    static let markerName = ".swift-astro-build"

    /// Refuses a directory the builder did not create, so `--out .` cannot touch a project,
    /// then marks the build as in progress.
    init(directory: URL) throws {
        self.directory = directory
        let fm = FileManager.default
        let marker = directory.appending(path: Self.markerName)
        var previous = DistIndex()
        previous.files = []
        if fm.fileExists(atPath: directory.path) {
            let contents = try fm.contentsOfDirectory(atPath: directory.path)
            guard contents.isEmpty || fm.fileExists(atPath: marker.path) else {
                throw SiteBuildError(["\(directory.path) exists and was not created by swift-astro; refusing to overwrite it"])
            }
            if let data = try? Data(contentsOf: marker), let index = DistIndex.decode(data) {
                previous = index
            } else if !contents.isEmpty {
                // A marker from an older build without a file list: start clean once.
                try fm.removeItem(at: directory)
            }
        }
        self.previous = previous
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var inProgress = previous
        inProgress.complete = false
        try inProgress.encoded().write(to: marker)
    }

    var writtenCount: Int { counts.withLock { $0.written } }
    var unchangedCount: Int { counts.withLock { $0.unchanged } }
    var files: [String] { written.withLock { $0.sorted() } }

    func write(_ data: Data, to path: String) throws {
        try write(data, to: path, etag: nil)
    }

    /// Writes `data` at `path` unless the file already holds exactly these bytes. For pages,
    /// `etag` lets an unchanged file be skipped without reading it.
    func write(_ data: Data, to path: String, etag: String?) throws {
        let url = directory.appending(path: path)
        written.withLock { _ = $0.insert(path) }
        let fm = FileManager.default
        if Self.fileSize(url.path) == data.count {
            let sameETag = etag != nil && pageETag(for: path) == etag
            if sameETag || (try? Data(contentsOf: url)) == data {
                counts.withLock { $0.unchanged += 1 }
                return
            }
        }
        let parent = url.deletingLastPathComponent().path
        let needsDirectory = createdDirectories.withLock { $0.insert(parent).inserted }
        if needsDirectory { try fm.createDirectory(atPath: parent, withIntermediateDirectories: true) }
        try data.write(to: url)
        counts.withLock { $0.written += 1 }
    }

    /// Puts a file from a cache at `path`: a clone or hard link where possible, else a copy. Files
    /// are named by content, so an existing file of the same size is left alone. Returns
    /// the file's size.
    func link(_ source: URL, to path: String) throws -> Int {
        let url = directory.appending(path: path)
        written.withLock { _ = $0.insert(path) }
        let fm = FileManager.default
        guard let size = Self.fileSize(source.path) else { throw SiteBuildError(["\(source.path) is missing from the image cache"]) }
        let existing = Self.fileSize(url.path)
        if existing == size {
            counts.withLock { $0.unchanged += 1 }
            return size
        }
        let parent = url.deletingLastPathComponent().path
        let needsDirectory = createdDirectories.withLock { $0.insert(parent).inserted }
        if needsDirectory { try fm.createDirectory(atPath: parent, withIntermediateDirectories: true) }
        if existing != nil { try? fm.removeItem(at: url) }
        if !Self.share(source.path, at: url.path) {
            try fm.copyItem(at: source, to: url)
        }
        counts.withLock { $0.written += 1 }
        return size
    }

    /// Shares a cached file's bytes instead of copying them: a copy-on-write clone on APFS,
    /// which took 0.14 ms a file against 0.31 ms for a hard link, else a hard link.
    static func share(_ source: String, at destination: String) -> Bool {
        #if canImport(Darwin)
        if clonefile(source, destination, 0) == 0 { return true }
        return Darwin.link(source, destination) == 0
        #elseif canImport(Glibc)
        return Glibc.link(source, destination) == 0
        #else
        return Musl.link(source, destination) == 0
        #endif
    }

    /// A file's size from `stat(2)`. `FileManager.attributesOfItem` also reads extended
    /// attributes, which made a warm build of 45,000 image variants spend seconds in the kernel.
    static func fileSize(_ path: String) -> Int? {
        var info = stat()
        return stat(path, &info) == 0 ? Int(info.st_size) : nil
    }

    private func pageETag(for path: String) -> String? {
        guard path.hasSuffix("index.html") else { return nil }
        let routePath = "/" + path.dropLast("index.html".count)
        return previous.pages[String(routePath)]?.etag
    }

    /// Removes files the previous build owned that this build did not write, then empty
    /// directories they leave behind. Returns the removed paths.
    @discardableResult
    func removeStaleFiles() throws -> [String] {
        let current = written.withLock { $0 }
        let stale = (previous.files ?? []).filter { !current.contains($0) }.sorted()
        let fm = FileManager.default
        for path in stale {
            try? fm.removeItem(at: directory.appending(path: path))
            var dir = directory.appending(path: path).deletingLastPathComponent()
            while dir.path.count > directory.path.count,
                  let contents = try? fm.contentsOfDirectory(atPath: dir.path), contents.isEmpty {
                try? fm.removeItem(at: dir)
                dir = dir.deletingLastPathComponent()
            }
        }
        return stale
    }

    /// Writes the final index, marking the build complete.
    func finish(_ index: DistIndex) throws {
        var index = index
        index.complete = true
        index.files = files
        try index.encoded().write(to: directory.appending(path: Self.markerName))
    }
}
