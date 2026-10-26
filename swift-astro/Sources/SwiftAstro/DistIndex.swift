import Foundation

/// What the static build wrote, saved in `dist/.swift-astro-build`: every prerendered
/// page with its ETag, content date and budget measurement, and every file the build owns.
/// The production server loads it at startup, and the next build uses it to skip unchanged
/// files, reuse budget measurements and remove stale files.
struct DistIndex: Codable, Sendable {
    struct Entry: Codable, Sendable {
        var etag: String
        var lastModified: Date?
        /// Absent in builds from before per-page cache policy; the default applies then.
        var cacheControl: String?
        /// Compressed size from the last budget measurement, keyed to `etag` and `method`.
        var compressedSize: Int?
        var compressionMethod: String?
    }

    var note = "Written by the swift-astro static build. Files listed here are owned by the build."
    /// False while a build is writing; a build that fails leaves it false.
    var complete: Bool? = true
    var pages: [String: Entry] = [:]
    /// Every file the build wrote, relative to the output directory.
    var files: [String]? = []
    /// Compressed sizes of shared assets, keyed by `method:contentHash`.
    var assetSizes: [String: Int]? = [:]
    /// The site's ``Site/basePath`` when it has one: the URL path the folder is served
    /// under. The swift-astro tool's `preview` and `dev` read it.
    var basePath: String?

    static func etag(for body: Data) -> String {
        "\"" + String(SHA256.hex(body).prefix(16)) + "\""
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) -> DistIndex? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DistIndex.self, from: data)
    }

    static func load(from directory: URL) throws -> DistIndex {
        let url = directory.appending(path: ".swift-astro-build")
        guard let data = try? Data(contentsOf: url) else {
            throw SiteBuildError(["\(directory.path) has no swift-astro build; run `build` before serving in production"])
        }
        guard let index = decode(data) else {
            throw SiteBuildError(["\(url.path) is from an older swift-astro build; rebuild before serving"])
        }
        guard index.complete != false else {
            throw SiteBuildError(["\(directory.path) holds an incomplete build (the last build failed or is still running); rebuild before serving"])
        }
        return index
    }
}
