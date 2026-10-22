import CVips
import Foundation
import SwiftAstro
// Re-exported, so `import SwiftAstroImages` is enough to set `site.imageEncoder = .libvips`.
@_exported import SwiftAstroAssets

/// The libvips image encoder: resizes with `vips_thumbnail` (shrink-on-load, EXIF
/// auto-rotation) and writes AVIF, WebP, JPEG and PNG without metadata. A site adds the
/// swift-astro-images package only when it uses `Image`, so sites without images never
/// link libvips.
///
///     site.imageEncoder = .libvips
///
/// libvips is a system library: `brew install vips` on macOS, `apt install libvips-dev`
/// (plus `libheif-plugin-aomenc` for AVIF) on Debian and Ubuntu.
public struct VipsImageEncoder: ImageEncoder {
    public init() {}

    /// `libvips-8.18.7`: cached files are kept per libvips version.
    public var identity: String { "libvips-" + ((try? Vips.start()) ?? "unavailable") }

    public func encode(source: URL, width: Int, outputs: [ImageOutput]) throws {
        _ = try Vips.start()
        guard let image = sa_vips_resize(source.path, Int32(width)) else { throw Vips.lastError("resize") }
        defer { sa_vips_release(image) }
        for output in outputs {
            let path = output.file.path
            let status: Int32 = switch output.format {
            case .avif: sa_vips_save_avif(image, path, Int32(output.quality), Int32(output.effort))
            case .webp: sa_vips_save_webp(image, path, Int32(output.quality))
            case .jpeg: sa_vips_save_jpeg(image, path, Int32(output.quality))
            case .png, .gif: sa_vips_save_png(image, path)
            }
            if status != 0 { throw Vips.lastError("save \(output.format.rawValue)") }
        }
    }
}

extension ImageEncoder where Self == VipsImageEncoder {
    /// libvips, from the `SwiftAstroImages` product.
    public static var libvips: VipsImageEncoder { VipsImageEncoder() }
}

/// Process-wide libvips setup and the calls that do not encode.
public enum Vips {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    private static let startup: Result<String, Failure> = {
        guard sa_vips_init() == 0 else { return .failure(lastError("start libvips")) }
        return .success(String(cString: sa_vips_version()))
    }()

    /// Starts libvips once and returns its version.
    @discardableResult
    public static func start() throws -> String {
        try startup.get()
    }

    /// Width and height as displayed, after EXIF orientation, from the header alone.
    public static func dimensions(of file: URL) throws -> (width: Int, height: Int) {
        try start()
        var width: Int32 = 0, height: Int32 = 0
        guard sa_vips_dimensions(file.path, &width, &height) == 0 else { throw lastError("read \(file.lastPathComponent)") }
        return (Int(width), Int(height))
    }

    static func lastError(_ action: String) -> Failure {
        guard let message = sa_vips_take_error() else { return Failure(description: "libvips could not \(action)") }
        defer { sa_vips_free(message) }
        let text = String(cString: message).trimmingCharacters(in: .whitespacesAndNewlines)
        return Failure(description: "libvips could not \(action)" + (text.isEmpty ? "" : ": \(text)"))
    }
}
