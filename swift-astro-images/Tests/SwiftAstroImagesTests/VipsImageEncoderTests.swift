import Foundation
import SampleShared
@testable import SampleSiteKit
@testable import SwiftAstro
@testable import SwiftAstroAssets
import SwiftAstroImages
import SwiftAstroTesting
import Testing

private func temporary(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)")
}

/// The first bytes of each format, to check what libvips wrote.
private func looksLike(_ format: ImageFormat, _ data: Data) -> Bool {
    let b = [UInt8](data.prefix(12))
    switch format {
    case .avif: return b.count == 12 && b[4..<8].elementsEqual("ftyp".utf8) && b[8..<12].elementsEqual("avif".utf8)
    case .webp: return b.count == 12 && b[0..<4].elementsEqual("RIFF".utf8) && b[8..<12].elementsEqual("WEBP".utf8)
    case .jpeg: return b.starts(with: [0xFF, 0xD8, 0xFF])
    case .png: return b.starts(with: [0x89, 0x50, 0x4E, 0x47])
    case .gif: return b.starts(with: Array("GIF8".utf8))
    }
}

@Suite("libvips encoder", .serialized)
struct VipsImageEncoderTests {
    @Test func startsAndNamesItsVersion() throws {
        let version = try Vips.start()
        #expect(version.hasPrefix("8."))
        #expect(VipsImageEncoder().identity == "libvips-" + version)
    }

    /// The build plugin reads sizes from file headers in Swift; libvips must agree, or the
    /// HTML would promise dimensions the variants do not have.
    @Test func pluginDimensionsMatchLibvips() throws {
        for asset in ImageAsset.all {
            let url = try #require(asset.url)
            let (width, height) = try Vips.dimensions(of: url)
            #expect(width == asset.width && height == asset.height, "\(asset.source)")
        }
    }

    @Test func encodesEveryFormatAtTheRequestedWidth() throws {
        let dir = temporary("vips-encode")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let outputs = [ImageFormat.avif, .webp, .jpeg, .png].map {
            ImageOutput(format: $0, quality: 60, effort: 2, file: dir.appending(path: "out.\($0.fileExtension)"))
        }
        try VipsImageEncoder().encode(source: try #require(ImageAsset.harbour.url), width: 480, outputs: outputs)
        for output in outputs {
            let data = try Data(contentsOf: output.file)
            #expect(looksLike(output.format, data), "\(output.format)")
            let size = try Vips.dimensions(of: output.file)
            // 2400 × 1350 scaled to 480 wide keeps the aspect ratio.
            #expect(size.width == 480 && size.height == 270, "\(output.format): \(size)")
        }
        // Smaller output for the modern formats, as the point of the exercise.
        let bytes = Dictionary(uniqueKeysWithValues: outputs.map { ($0.format, (try? Data(contentsOf: $0.file).count) ?? 0) })
        #expect(bytes[.avif]! < bytes[.jpeg]! && bytes[.webp]! < bytes[.jpeg]!)
    }

    @Test func aCorruptSourceNamesTheFile() throws {
        let dir = temporary("vips-corrupt")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appending(path: "broken.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0]).write(to: source)
        let error = #expect(throws: Vips.Failure.self) {
            try VipsImageEncoder().encode(source: source, width: 100, outputs: [ImageOutput(format: .jpeg, quality: 75, effort: 0, file: dir.appending(path: "out.jpg"))])
        }
        #expect(error?.description.hasPrefix("libvips could not resize") == true)
    }
}

@Suite("Sample site built with libvips", .serialized)
struct SampleImageBuildTests {
    func site(_ encoder: any ImageEncoder, cache: URL) -> Site<Route> {
        var site = makeSampleSite(stage: .production)
        site.imageEncoder = encoder
        site.imageCacheDirectory = cache
        return site
    }

    @Test func everyVariantIsARealImageOfItsWidth() async throws {
        let out = temporary("vips-dist"), cache = temporary("vips-cache")
        defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: cache) }
        let builder = StaticBuilder(site: site(.libvips, cache: cache), outputDirectory: out)
        let report = try await builder.build()
        // harbour (2400): 5 widths, field (1600): 4, diagram (1200): 3; three formats each.
        #expect(report.counters["images.variants"] == 36 && report.counters["images.encoded"] == 36)
        let dir = out.appending(path: "_astro/images")
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) {
            let file = dir.appending(path: name)
            let format = try #require(ImageFormat.allCases.first { name.hasSuffix("." + $0.fileExtension) })
            #expect(looksLike(format, try Data(contentsOf: file)), "\(name)")
            // hero-1280.1a2b3c4d5e.avif → 1280
            let width = Int(name.split(separator: ".")[0].split(separator: "-").last!)
            #expect(try Vips.dimensions(of: file).width == width, "\(name)")
        }
        let again = try await builder.build()
        #expect(again.counters["images.encoded"] == 0)
    }

    /// Variant names never depend on the encoder, so the HTML a libvips build writes is the
    /// one the placeholder build writes, on any machine and any libvips version.
    @Test func htmlDoesNotDependOnTheEncoder() async throws {
        var pages: [String] = []
        for encoder in [VipsImageEncoder() as any ImageEncoder, PlaceholderImageEncoder()] {
            let out = temporary("parity-dist"), cache = temporary("parity-cache")
            defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: cache) }
            let builder = StaticBuilder(site: site(encoder, cache: cache), outputDirectory: out)
            try await builder.build()
            pages.append(try String(contentsOf: out.appending(path: "index.html"), encoding: .utf8))
        }
        #expect(pages[0] == pages[1])
        #expect(pages[0].contains("fetchpriority=\"high\""))
    }
}
