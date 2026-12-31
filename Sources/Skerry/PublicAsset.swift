import Foundation

/// A file from a target's `Public/` folder. The build plugin generates one static symbol per
/// file (`PublicAsset.stylesCss`) with its content hash and SRI integrity, so a missing or
/// misspelled asset is a compile error and URLs change whenever content does.
public struct PublicAsset: Sendable, Hashable {
    /// Path inside `Public/`, for example `styles.css`.
    public let source: String
    public let contentHash: String
    /// `sha256-…` for the `integrity` attribute.
    public let integrity: String
    /// The file inside the target's resource bundle.
    public let url: URL?
    /// Contents generated at build time, such as the font stylesheet, instead of a file.
    let contents: Data?

    public init(source: String, contentHash: String, integrity: String, url: URL?) {
        // Under `skerry dev`, the file may have changed since the symbol was generated.
        if let edited = DevSources.edited(source, bundled: url, folders: DevSources.folders) {
            self = PublicAsset(source: source, contents: edited)
        } else {
            self = PublicAsset(source: source, contentHash: contentHash, integrity: integrity, url: url, contents: nil)
        }
    }

    private init(source: String, contentHash: String, integrity: String, url: URL?, contents: Data?) {
        self.source = source
        self.contentHash = contentHash
        self.integrity = integrity
        self.url = url
        self.contents = contents
    }

    /// An asset generated in memory, hashed like a `Public/` file.
    public init(source: String, contents: Data) {
        let bytes = [UInt8](contents)
        self.source = source
        self.contentHash = String(SHA256.hex(bytes).prefix(10))
        self.integrity = "sha256-" + SHA256.base64(bytes)
        self.url = nil
        self.contents = contents
    }

    /// The hashed, cache-forever URL: `/_skerry/styles.1a2b3c4d5e.css`.
    public var href: String {
        let name = (source as NSString).deletingPathExtension
        let ext = (source as NSString).pathExtension
        return "/_skerry/" + name + "." + contentHash + (ext.isEmpty ? "" : "." + ext)
    }

    public var contentType: String {
        switch (source as NSString).pathExtension.lowercased() {
        case "css": "text/css; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "svg": "image/svg+xml"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "webp": "image/webp"
        case "avif": "image/avif"
        case "ico": "image/x-icon"
        case "woff2": "font/woff2"
        case "wasm": "application/wasm"
        case "mp4", "m4v": "video/mp4"
        case "webm": "video/webm"
        case "vtt": "text/vtt; charset=utf-8"
        case "txt": "text/plain; charset=utf-8"
        case "json", "webmanifest": "application/json"
        case "xml": "application/xml; charset=utf-8"
        case "pdf": "application/pdf"
        default: "application/octet-stream"
        }
    }

    public func data() throws -> Data {
        if let contents { return contents }
        guard let url else { throw SiteBuildError(["Public/\(source) is missing from the resource bundle"]) }
        return try Data(contentsOf: url)
    }
}
