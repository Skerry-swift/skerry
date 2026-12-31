import Foundation
import Synchronization

// Indexable images and videos: a permanent address each, without the content hash of
// `/_skerry/` URLs, so what a search engine indexed stays where it was when the file is
// edited. They are listed in the sitemap under those addresses.

/// A file served at a permanent address, as a rendered page recorded it.
package struct PermanentFile: Sendable {
    /// Relative to the site's root, such as `/media/photos/harbour.jpg`.
    package let path: String
    /// Says what the file holds, so two files cannot take one address.
    let identity: String
    /// The `Public/` file to write there; nil when an extension writes it.
    let asset: PublicAsset?

    package init(path: String, identity: String) {
        self.path = path
        self.identity = identity
        asset = nil
    }

    private init(path: String, asset: PublicAsset) {
        self.path = path
        identity = asset.contentHash
        self.asset = asset
    }

    /// The files with an address that pages of this process named, for the server.
    static let rendered = Mutex<[String: PublicAsset]>([:])

    /// `/media/` and the file's path in its folder, made safe for a URL.
    package static func path(for source: String, extension replacement: String? = nil) -> String {
        var name = source as NSString
        let ext = replacement ?? name.pathExtension.lowercased()
        name = name.deletingPathExtension as NSString
        let segments = (name as String).split(separator: "/").map { segment in
            let cleaned = segment.lowercased().map { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "_" ? $0 : "-" }
            return String(cleaned).split(separator: "-").joined(separator: "-")
        }
        return "/media/" + segments.joined(separator: "/") + (ext.isEmpty ? "" : "." + ext)
    }

    /// Records `asset` at its permanent address for the page being rendered, and returns it.
    static func record(_ asset: PublicAsset) -> String {
        let path = path(for: asset.source)
        rendered.withLock { $0[path] = asset }
        PageRendering.record(PermanentFile(path: path, asset: asset))
        return path
    }

    static func conflicts(_ files: [PermanentFile]) -> [String] {
        Dictionary(grouping: files, by: \.path).filter { Set($0.value.map(\.identity)).count > 1 }.keys.sorted()
            .map { "two different files would both be served at \($0); rename one" }
    }
}

/// An indexable image on a page, by its path relative to the site's root.
struct ImageListing: Sendable {
    let path: String
}

/// An indexable video on a page: what the sitemap and JSON-LD say about it.
struct VideoListing: Sendable {
    let path: String
    let thumbnailPath: String
    let title: String
    let description: String
    let uploaded: Date
    let duration: Int?

    func absolute(under baseURL: String) -> VideoListing {
        VideoListing(path: baseURL + path, thumbnailPath: baseURL + thumbnailPath, title: title, description: description, uploaded: uploaded, duration: duration)
    }
}
