import Foundation
import SkerryCodegenCore
import Testing

/// The sample site's `Assets/`, used as real-world fixtures.
private let sampleAssets = BuildHarness.packageRoot.appending(path: "Examples/SampleSiteKit/Assets")

private func bytes(_ path: String) throws -> [UInt8] {
    try [UInt8](Data(contentsOf: sampleAssets.appending(path: path)))
}

@Suite("Image headers")
struct ImageHeaderTests {
    @Test func readsTheSampleImages() throws {
        #expect(try ImageHeader.read(bytes("harbour.jpg")) == ImageHeader(format: .jpeg, width: 2400, height: 1350, hasAlpha: false))
        #expect(try ImageHeader.read(bytes("diagram.png")) == ImageHeader(format: .png, width: 1200, height: 800, hasAlpha: false))
    }

    /// A JPEG whose EXIF orientation is 6 (rotate 90°) reports its displayed size, as
    /// libvips' auto-rotation produces it.
    @Test func exifOrientationSwapsTheSize() throws {
        func jpeg(orientation: UInt8?) -> [UInt8] {
            var out: [UInt8] = [0xFF, 0xD8]
            if let orientation {
                // Big-endian TIFF with one IFD0 entry: tag 0x0112, SHORT, count 1.
                let tiff: [UInt8] = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0]
                let payload: [UInt8] = Array("Exif".utf8) + [0, 0] + tiff
                out += [0xFF, 0xE1, UInt8((payload.count + 2) >> 8), UInt8((payload.count + 2) & 0xFF)] + payload
            }
            // SOF0: length 17, precision 8, height 100, width 200, 3 components.
            out += [0xFF, 0xC0, 0, 17, 8, 0, 100, 0, 200, 3] + [UInt8](repeating: 0, count: 9)
            return out + [0xFF, 0xD9]
        }
        #expect(try ImageHeader.read(jpeg(orientation: nil)) == ImageHeader(format: .jpeg, width: 200, height: 100, hasAlpha: false))
        #expect(try ImageHeader.read(jpeg(orientation: 1)) == ImageHeader(format: .jpeg, width: 200, height: 100, hasAlpha: false))
        #expect(try ImageHeader.read(jpeg(orientation: 6)) == ImageHeader(format: .jpeg, width: 100, height: 200, hasAlpha: false))
    }

    @Test func pngAlphaComesFromColorTypeOrTRNS() throws {
        func png(colorType: UInt8, trns: Bool) -> [UInt8] {
            var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13] + Array("IHDR".utf8)
            out += [0, 0, 1, 0, 0, 0, 0, 64, 8, colorType, 0, 0, 0, 0, 0, 0, 0]
            if trns { out += [0, 0, 0, 1] + Array("tRNS".utf8) + [0, 0, 0, 0, 0] }
            return out + [0, 0, 0, 0] + Array("IDAT".utf8)
        }
        #expect(try ImageHeader.read(png(colorType: 2, trns: false)).hasAlpha == false)
        #expect(try ImageHeader.read(png(colorType: 6, trns: false)).hasAlpha == true)
        #expect(try ImageHeader.read(png(colorType: 3, trns: true)) == ImageHeader(format: .png, width: 256, height: 64, hasAlpha: true))
    }

    @Test func webpAndGIF() throws {
        let riff: [UInt8] = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WEBP".utf8)
        // VP8X: flags with alpha, canvas 300 × 150 stored minus one, little-endian 24-bit.
        let vp8x = riff + Array("VP8X".utf8) + [10, 0, 0, 0, 0x10, 0, 0, 0, 43, 1, 0, 149, 0, 0] + [0, 0, 0, 0]
        #expect(try ImageHeader.read(vp8x) == ImageHeader(format: .webp, width: 300, height: 150, hasAlpha: true))
        // VP8L: 14-bit width and height minus one after the 0x2F signature.
        let bits = (300 - 1) | (150 - 1) << 14
        let vp8l = riff + Array("VP8L".utf8) + [0, 0, 0, 0, 0x2F, UInt8(bits & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 24 & 0xFF)] + [0, 0, 0, 0, 0]
        #expect(try ImageHeader.read(vp8l) == ImageHeader(format: .webp, width: 300, height: 150, hasAlpha: false))
        let gif: [UInt8] = Array("GIF89a".utf8) + [0x2C, 0x01, 0x96, 0x00]
        #expect(try ImageHeader.read(gif) == ImageHeader(format: .gif, width: 300, height: 150, hasAlpha: true))
        #expect(throws: ImageHeader.Unsupported.self) { try ImageHeader.read(Array("<svg></svg>".utf8)) }
    }
}

@Suite("Font metrics from WOFF2")
struct FontMetricsTests {
    /// Values match the font's own tables (Source Serif 4: 1000 units per em, hhea 1036 / -335 / 0).
    @Test func readsTheSampleFonts() throws {
        let regular = try FontMetricsReader.read(bytes("Fonts/SourceSerif4-Regular.woff2"))
        #expect(regular.unitsPerEm == 1000)
        #expect(regular.ascender == 1036 && regular.descender == -335 && regular.lineGap == 0)
        #expect(regular.weight == 400 && !regular.italic && regular.weightRange == nil)
        #expect(regular.averageWidth == 453)
        let bold = try FontMetricsReader.read(bytes("Fonts/SourceSerif4-Bold.woff2"))
        #expect(bold.weight == 700 && bold.averageWidth > regular.averageWidth)
    }

    @Test func rejectsOtherFormats() {
        #expect(throws: FontMetricsReader.Failure.self) { try FontMetricsReader.read(Array("wOFF....".utf8) + [UInt8](repeating: 0, count: 64)) }
        #expect(throws: FontMetricsReader.Failure.self) { try FontMetricsReader.read([UInt8](repeating: 7, count: 64)) }
        // A WOFF2 header whose data is not valid brotli.
        var broken = [UInt8](repeating: 0, count: 64)
        broken.replaceSubrange(0..<4, with: Array("wOF2".utf8))
        #expect(throws: FontMetricsReader.Failure.self) { try FontMetricsReader.read(broken) }
    }
}

@Suite("Assets/ symbols")
struct AssetsGeneratorTests {
    func folder(_ files: [String: [UInt8]]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "assets-\(UUID().uuidString)")
        for (path, data) in files {
            let url = dir.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(data).write(to: url)
        }
        return dir
    }

    @Test func generatesImageAndFontSymbols() throws {
        let dir = try folder([
            "hero.jpg": try bytes("harbour.jpg"),
            "posts/first-diagram.png": try bytes("diagram.png"),
            "Fonts/Brand-Regular.woff2": try bytes("Fonts/SourceSerif4-Regular.woff2"),
            "Fonts/OFL.txt": Array("license".utf8),
        ])
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = try AssetsGenerator.source(assetsDir: dir)
        // Images are rows of one raw string, in path order, and symbols index into it.
        #expect(source.contains("private let imageAssetTable = ImageAssetTable(#\"\"\"\nhero.jpg\tjpeg\t2400\t1350\t0\t"))
        #expect(source.contains("posts/first-diagram.png\tpng\t1200\t800\t0\t"))
        #expect(source.contains("\"\"\"#, bundle: Bundle.module)"))
        #expect(source.contains("static var hero: ImageAsset { imageAssetTable.images[0] }"))
        #expect(source.contains("static var postsFirstDiagram: ImageAsset { imageAssetTable.images[1] }"))
        #expect(source.contains("static var all: [ImageAsset] { imageAssetTable.images }"))
        #expect(source.contains("static let fontsBrandRegular = FontFile("))
        #expect(source.contains("unitsPerEm: 1000, ascender: 1036, descender: -335, lineGap: 0,"))
        #expect(source.contains(#"Bundle.module.url(forResource: "Assets/Fonts/Brand-Regular.woff2", withExtension: nil)"#))
        #expect(!source.contains("OFL"))
    }

    /// A package reached through a symlink, as the sample site reaches this one through
    /// Examples/skerry, gets the same names and files as through its real path.
    @Test func aSymlinkInThePathChangesNothing() throws {
        let dir = try folder(["a/b/Assets/posts/hero.jpg": try bytes("harbour.jpg")])
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appending(path: "a-longer-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appending(path: "a"))
        let real = dir.appending(path: "a/b/Assets"), linked = link.appending(path: "b/Assets")
        #expect(try AssetsGenerator.source(assetsDir: linked) == AssetsGenerator.source(assetsDir: real))
        let source = try PublicAssetsGenerator.source(publicDir: linked)
        #expect(source == (try PublicAssetsGenerator.source(publicDir: real)))
        #expect(source.contains("static let postsHeroJpg = PublicAsset("))
    }

    @Test func reportsEveryBadFileAtOnce() throws {
        let dir = try folder([
            "logo.svg": Array("<svg/>".utf8),
            "Fonts/Brand.ttf": [0, 1, 0, 0],
            "broken.png": Array("not a png".utf8),
            "a-b.jpg": try bytes("harbour.jpg"),
            "a_b.png": try bytes("diagram.png"),
        ])
        defer { try? FileManager.default.removeItem(at: dir) }
        let problem = try #require(throws: AssetsGenerator.Problem.self) { try AssetsGenerator.source(assetsDir: dir) }
        let text = problem.messages.joined(separator: "\n")
        #expect(problem.messages.count == 4, "\(text)")
        #expect(text.contains("logo.svg: unsupported asset type .svg; SVG files go in Public/"))
        #expect(text.contains("Brand.ttf: unsupported asset type .ttf; convert it to WOFF2"))
        #expect(text.contains("broken.png: not a JPEG, PNG, WebP or GIF file"))
        #expect(text.contains("both map to ImageAsset.aB"))
    }
}
