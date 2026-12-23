import Foundation

/// A `Public/` file served at a path of its own instead of its hashed `/_skerry/` URL, for
/// `Site(fixedFiles:)`: files other systems fetch by a path they already know.
///
/// ```swift
/// fixedFiles: [
///     .at("/.well-known/apple-app-site-association", .wellKnownAppleAppSiteAssociation, contentType: "application/json"),
///     .at("/ads.txt", .adsTxt),
///     .at("/press/kit.pdf", .pressKitPdf),
/// ]
/// ```
///
/// The path is part of the site's public contract, so it is written out rather than taken
/// from the file's place in `Public/` (whose dot folders get no symbol). The file is revalidated
/// on every request instead of cached forever, since its URL does not change with its
/// contents. The server answers a fixed file before any route. The build fails when two files
/// share a path, or when a path is under `/_skerry/`, matches a redirect or a route history
/// entry, or collides with any other file the build writes, such as a prerendered page.
public struct FixedFile: Sendable, Hashable {
    /// The served path, such as `/ads.txt`.
    public let path: String
    public let asset: PublicAsset
    public let contentType: String

    /// Serves `asset` at `path`. `contentType` defaults to the one the asset's extension
    /// implies; pass it for extensionless files such as `apple-app-site-association`.
    public static func at(_ path: String, _ asset: PublicAsset, contentType: String? = nil) -> FixedFile {
        FixedFile(path: path, asset: asset, contentType: contentType ?? asset.contentType)
    }

    init(path: String, asset: PublicAsset, contentType: String) {
        precondition(path.hasPrefix("/") && !path.hasSuffix("/"), "a fixed file's path must start with / and name a file, got \(path)")
        // Only unreserved characters, so the path needs no percent-encoding and means the same
        // to the server, the static host and the file system.
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~/")
        precondition(path.allSatisfy(allowed.contains), "a fixed file's path may use only letters, digits, - . _ ~ and /, got \(path)")
        let segments = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        precondition(!segments.contains(where: \.isEmpty), "a fixed file's path cannot have empty segments, got \(path)")
        // Hosts and the preview skip dot files; /.well-known/ (RFC 8615) is the one exception.
        precondition(segments.indices.allSatisfy { !segments[$0].hasPrefix(".") || ($0 == 0 && segments[$0] == ".well-known" && segments.count > 1) },
                     "a fixed file's path cannot have segments that start with a dot, other than a leading /.well-known/, got \(path)")
        self.path = path
        self.asset = asset
        self.contentType = contentType
    }

    /// The file's place in the output directory.
    var relativePath: String { String(path.dropFirst()) }

    /// `public, max-age=0, must-revalidate`, as for prerendered HTML: the URL stays the
    /// same when the contents change.
    static let cacheControl = "public, max-age=0, must-revalidate"
}

enum FixedFileCheck {
    /// Problems found before rendering: paths that are declared twice, under `/_skerry/`,
    /// or that a redirect answers. Prerendered pages are checked at write time, through
    /// their files.
    static func problems<Route: Routable>(site: Site<Route>) -> [String] {
        var problems: [String] = []
        var seen: Set<String> = []
        for file in site.fixedFiles {
            if !seen.insert(file.path).inserted {
                problems.append("fixed file \(file.path) is declared twice in Site(fixedFiles:)")
            }
            if file.path.hasPrefix("/_skerry/") {
                problems.append("fixed file \(file.path) is under /_skerry/, which holds the build's hashed assets")
            }
            // Cloudflare Pages follows a matching redirect even when a file exists, so a path
            // that is also a redirect would answer differently there and on the server.
            guard let location = RouteLocation(path: file.path) else { continue }
            if Route.historicalRedirect(for: location.segments) != nil || site.siteRedirect(for: location.segments) != nil {
                problems.append("fixed file \(file.path) is also a redirect (in Site(redirects:) or route history)")
            }
        }
        return problems
    }

    /// Problems found at write time: a fixed file that would replace, or share a folder
    /// name with, a file the build already wrote or writes afterwards.
    static func collisions(_ files: [FixedFile], with written: [String]) -> [String] {
        let taken = Set(written)
        let directories = Set(written.flatMap { path in
            let parts = path.split(separator: "/")
            return parts.indices.dropLast().map { parts[...$0].joined(separator: "/") }
        })
        var problems: [String] = []
        for file in files {
            let path = file.relativePath
            let parts = path.split(separator: "/")
            if taken.contains(path) {
                problems.append("fixed file \(file.path) would replace /\(path), which the build writes")
            } else if directories.contains(path) {
                problems.append("fixed file \(file.path) is a folder the build writes into")
            } else if let parent = parts.indices.dropLast().map({ parts[...$0].joined(separator: "/") }).first(where: taken.contains) {
                problems.append("fixed file \(file.path) is inside /\(parent), which the build writes as a file")
            }
        }
        return problems
    }
}
