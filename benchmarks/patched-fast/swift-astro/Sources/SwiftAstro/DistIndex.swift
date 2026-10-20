import Foundation

/// What the static build wrote, saved in `dist/.swift-astro-build`: every prerendered
/// page with its ETag and content date. The production server loads it at startup, so it
/// can answer conditional requests for files it never renders.
struct DistIndex: Codable, Sendable {
    struct Entry: Codable, Sendable {
        var etag: String
        var lastModified: Date?
    }

    var note = "Written by the swift-astro static build. The whole directory is replaced on every build."
    var pages: [String: Entry] = [:]

    static func etag(for body: Data) -> String {
        "\"" + String(SHA256.hex(body).prefix(16)) + "\""
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func load(from directory: URL) throws -> DistIndex {
        let url = directory.appending(path: ".swift-astro-build")
        guard let data = try? Data(contentsOf: url) else {
            throw SiteBuildError(["\(directory.path) has no swift-astro build; run `build` before serving in production"])
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(DistIndex.self, from: data)
        } catch {
            throw SiteBuildError(["\(url.path) is from an older swift-astro build; rebuild before serving"])
        }
    }
}
