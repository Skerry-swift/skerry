import Foundation
import SwiftAstro

/// An `ImageEncoder` for tests: writes a few bytes naming the format and width instead of
/// encoding, so builds that render `Image` run without libvips. Point the build's
/// `site.imageCacheDirectory` at a temporary directory. It lives here rather than in
/// SwiftAstroTesting so that module, which every site's tests may use, stays free of assets.
public struct PlaceholderImageEncoder: ImageEncoder {
    public init() {}

    public var identity: String { "placeholder-1" }

    public func encode(source: URL, width: Int, outputs: [ImageOutput]) throws {
        for output in outputs {
            try Data("placeholder \(output.format.rawValue) \(width)w q\(output.quality)\n".utf8).write(to: output.file)
        }
    }
}
