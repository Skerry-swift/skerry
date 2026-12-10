import Foundation

/// The size and format of a raster image, read from its header in pure Swift so the build
/// plugin needs no image library. Dimensions are as displayed: a JPEG whose EXIF
/// orientation rotates it by 90° reports its width and height swapped, matching what
/// libvips produces after auto-rotation.
public struct ImageHeader: Equatable, Sendable {
    public enum Format: String, Sendable {
        case jpeg, png, webp, gif
    }

    public var format: Format
    public var width: Int
    public var height: Int
    public var hasAlpha: Bool

    public init(format: Format, width: Int, height: Int, hasAlpha: Bool) {
        self.format = format
        self.width = width
        self.height = height
        self.hasAlpha = hasAlpha
    }

    public struct Unsupported: Error, CustomStringConvertible {
        public let description: String
    }

    public static func read(_ bytes: [UInt8]) throws -> ImageHeader {
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return try jpeg(bytes) }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return try png(bytes) }
        if bytes.count >= 12, bytes[0..<4].elementsEqual("RIFF".utf8), bytes[8..<12].elementsEqual("WEBP".utf8) { return try webp(bytes) }
        if bytes.starts(with: Array("GIF87a".utf8)) || bytes.starts(with: Array("GIF89a".utf8)) {
            guard bytes.count >= 10 else { throw Unsupported(description: "truncated GIF header") }
            return ImageHeader(format: .gif, width: le16(bytes, 6), height: le16(bytes, 8), hasAlpha: true)
        }
        throw Unsupported(description: "not a JPEG, PNG, WebP or GIF file")
    }

    static func be16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
    static func be32(_ b: [UInt8], _ i: Int) -> Int { be16(b, i) << 16 | be16(b, i + 2) }
    static func le16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
    static func le24(_ b: [UInt8], _ i: Int) -> Int { le16(b, i) | Int(b[i + 2]) << 16 }

    private static func png(_ b: [UInt8]) throws -> ImageHeader {
        guard b.count >= 33, b[12..<16].elementsEqual("IHDR".utf8) else { throw Unsupported(description: "PNG without IHDR") }
        let colorType = b[25]
        // Alpha from the color type (4: gray + alpha, 6: RGBA) or a tRNS chunk before IDAT.
        var alpha = colorType == 4 || colorType == 6
        var i = 33
        while !alpha, i + 8 <= b.count {
            let length = be32(b, i)
            let type = b[(i + 4)..<(i + 8)]
            if type.elementsEqual("tRNS".utf8) { alpha = true }
            if type.elementsEqual("IDAT".utf8) { break }
            i += 12 + length
        }
        return ImageHeader(format: .png, width: be32(b, 16), height: be32(b, 20), hasAlpha: alpha)
    }

    private static func webp(_ b: [UInt8]) throws -> ImageHeader {
        guard b.count >= 30 else { throw Unsupported(description: "truncated WebP header") }
        let chunk = String(decoding: b[12..<16], as: UTF8.self)
        switch chunk {
        case "VP8X":
            let flags = b[20]
            return ImageHeader(format: .webp, width: le24(b, 24) + 1, height: le24(b, 27) + 1, hasAlpha: flags & 0x10 != 0)
        case "VP8L":
            let bits = Int(b[21]) | Int(b[22]) << 8 | Int(b[23]) << 16 | Int(b[24]) << 24
            return ImageHeader(format: .webp, width: (bits & 0x3FFF) + 1, height: ((bits >> 14) & 0x3FFF) + 1, hasAlpha: (bits >> 28) & 1 == 1)
        case "VP8 ":
            return ImageHeader(format: .webp, width: le16(b, 26) & 0x3FFF, height: le16(b, 28) & 0x3FFF, hasAlpha: false)
        default:
            throw Unsupported(description: "unknown WebP chunk \(chunk)")
        }
    }

    private static func jpeg(_ b: [UInt8]) throws -> ImageHeader {
        var i = 2
        var orientation = 1
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { i += 1; continue }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }
            if marker == 0xD8 || marker == 0x01 || (0xD0...0xD7).contains(marker) { i += 2; continue }
            let length = be16(b, i + 2)
            if marker == 0xE1, i + 10 <= b.count, b[(i + 4)..<(i + 10)].elementsEqual([0x45, 0x78, 0x69, 0x66, 0, 0]) {
                orientation = exifOrientation(Array(b[(i + 10)..<min(b.count, i + 2 + length)])) ?? orientation
            }
            // SOF0–SOF15, except DHT (C4), JPG (C8) and DAC (CC).
            if (0xC0...0xCF).contains(marker), marker != 0xC4, marker != 0xC8, marker != 0xCC {
                guard i + 9 <= b.count else { break }
                let height = be16(b, i + 5), width = be16(b, i + 7)
                let rotated = (5...8).contains(orientation)
                return ImageHeader(format: .jpeg, width: rotated ? height : width, height: rotated ? width : height, hasAlpha: false)
            }
            i += 2 + length
        }
        throw Unsupported(description: "JPEG without a frame header")
    }

    /// The orientation tag (0x0112) from IFD0 of a TIFF-structured EXIF block.
    static func exifOrientation(_ t: [UInt8]) -> Int? {
        guard t.count >= 8 else { return nil }
        let little = t[0] == 0x49
        func u16(_ i: Int) -> Int { little ? le16(t, i) : be16(t, i) }
        func u32(_ i: Int) -> Int { little ? (le16(t, i) | le16(t, i + 2) << 16) : be32(t, i) }
        let ifd = u32(4)
        guard ifd + 2 <= t.count else { return nil }
        let count = u16(ifd)
        for entry in 0..<count {
            let at = ifd + 2 + entry * 12
            guard at + 12 <= t.count else { return nil }
            if u16(at) == 0x0112 { return u16(at + 8) }
        }
        return nil
    }
}
