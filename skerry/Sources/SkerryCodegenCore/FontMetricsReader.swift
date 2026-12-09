import Foundation
#if canImport(Compression)
import Compression
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// Metrics read from a font's tables, in font units: what the framework needs for
/// `size-adjust` and the ascent, descent and line-gap overrides of a metric-matched
/// fallback face, plus the weight and style for `@font-face`.
public struct FontTableMetrics: Equatable, Sendable {
    public var unitsPerEm: Int
    /// `hhea` ascender, descender (negative) and line gap: what browsers use for line boxes
    /// unless `OS/2` sets USE_TYPO_METRICS.
    public var ascender: Int
    public var descender: Int
    public var lineGap: Int
    /// Width of an average lowercase letter or space, weighted by English letter frequency,
    /// from `cmap` and `hmtx`; `OS/2` xAvgCharWidth when `hmtx` is transformed.
    public var averageWidth: Int
    public var capHeight: Int?
    public var xHeight: Int?
    /// `OS/2` usWeightClass, or the `wght` axis range of a variable font.
    public var weight: Int
    public var weightRange: ClosedRange<Int>?
    public var italic: Bool
}

public enum FontMetricsReader {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
    }

    /// Reads a WOFF2 file, or a TrueType or OpenType file (used to derive the fallback
    /// fonts' built-in metrics).
    public static func read(_ bytes: [UInt8]) throws -> FontTableMetrics {
        let tables: [String: [UInt8]]
        if bytes.starts(with: Array("wOF2".utf8)) {
            tables = try woff2Tables(bytes)
        } else if bytes.starts(with: [0, 1, 0, 0]) || bytes.starts(with: Array("OTTO".utf8)) || bytes.starts(with: Array("true".utf8)) {
            tables = try sfntTables(bytes)
        } else if bytes.starts(with: Array("wOFF".utf8)) {
            throw Failure(description: "WOFF 1.0 is not supported; use WOFF2")
        } else {
            throw Failure(description: "not a WOFF2, TrueType or OpenType font")
        }
        return try metrics(tables)
    }

    // MARK: - Containers

    /// WOFF2 table tags by their index in the table directory's flags byte (WOFF2 §5.1).
    static let knownTags = [
        "cmap", "head", "hhea", "hmtx", "maxp", "name", "OS/2", "post", "cvt ", "fpgm", "glyf", "loca", "prep",
        "CFF ", "VORG", "EBDT", "EBLC", "gasp", "hdmx", "kern", "LTSH", "PCLT", "VDMX", "vhea", "vmtx", "BASE",
        "GDEF", "GPOS", "GSUB", "EBSC", "JSTF", "MATH", "CBDT", "CBLC", "COLR", "CPAL", "SVG ", "sbix", "acnt",
        "avar", "bdat", "bloc", "bsln", "cvar", "fdsc", "feat", "fmtx", "fvar", "gvar", "hsty", "just", "lcar",
        "mort", "morx", "opbd", "prop", "trak", "Zapf", "Silf", "Glat", "Gloc", "Feat", "Sill",
    ]

    static func woff2Tables(_ b: [UInt8]) throws -> [String: [UInt8]] {
        guard b.count >= 48 else { throw Failure(description: "truncated WOFF2 header") }
        if b[4..<8].elementsEqual("ttcf".utf8) { throw Failure(description: "WOFF2 font collections are not supported") }
        let numTables = ImageHeader.be16(b, 12)
        let compressedLength = ImageHeader.be32(b, 20)
        var i = 48
        func base128() throws -> Int {
            var value = 0
            for n in 0..<5 {
                guard i < b.count else { break }
                let byte = Int(b[i]); i += 1
                if n == 0 && byte == 0x80 { break }
                value = value << 7 | (byte & 0x7F)
                if byte & 0x80 == 0 { return value }
            }
            throw Failure(description: "bad UIntBase128 in the WOFF2 table directory")
        }
        // (tag, length in the decompressed stream, transformed)
        var entries: [(String, Int, Bool)] = []
        for _ in 0..<numTables {
            guard i < b.count else { throw Failure(description: "truncated WOFF2 table directory") }
            let flags = Int(b[i]); i += 1
            let tag: String
            if flags & 0x3F == 0x3F {
                guard i + 4 <= b.count else { throw Failure(description: "truncated WOFF2 table directory") }
                tag = String(decoding: b[i..<(i + 4)], as: UTF8.self); i += 4
            } else {
                tag = knownTags[flags & 0x3F]
            }
            let version = flags >> 6
            let length = try base128()
            // glyf and loca are transformed unless the version is 3; every other table only
            // when the version is non-zero.
            let transformed = (tag == "glyf" || tag == "loca") ? version != 3 : version != 0
            entries.append((tag, transformed ? try base128() : length, transformed))
        }
        guard i + compressedLength <= b.count else { throw Failure(description: "truncated WOFF2 data") }
        let total = entries.reduce(0) { $0 + $1.1 }
        let stream = try Brotli.decompress(Array(b[i..<(i + compressedLength)]), expectedSize: total)
        guard stream.count == total else { throw Failure(description: "WOFF2 data decompressed to \(stream.count) bytes, expected \(total)") }
        var tables: [String: [UInt8]] = [:]
        var offset = 0
        for (tag, length, transformed) in entries {
            // Transformed tables (glyf, loca, and hmtx in version 1) are not needed here.
            if !transformed { tables[tag] = Array(stream[offset..<(offset + length)]) }
            offset += length
        }
        return tables
    }

    static func sfntTables(_ b: [UInt8]) throws -> [String: [UInt8]] {
        guard b.count >= 12 else { throw Failure(description: "truncated font header") }
        var tables: [String: [UInt8]] = [:]
        for n in 0..<ImageHeader.be16(b, 4) {
            let at = 12 + n * 16
            guard at + 16 <= b.count else { throw Failure(description: "truncated table directory") }
            let tag = String(decoding: b[at..<(at + 4)], as: UTF8.self)
            let offset = ImageHeader.be32(b, at + 8), length = ImageHeader.be32(b, at + 12)
            guard offset + length <= b.count else { throw Failure(description: "table \(tag) runs past the end of the file") }
            tables[tag] = Array(b[offset..<(offset + length)])
        }
        return tables
    }

    // MARK: - Tables

    static func metrics(_ t: [String: [UInt8]]) throws -> FontTableMetrics {
        guard let head = t["head"], head.count >= 54, ImageHeader.be32(head, 12) == 0x5F0F3CF5 else {
            throw Failure(description: "missing or malformed head table")
        }
        guard let hhea = t["hhea"], hhea.count >= 36 else { throw Failure(description: "missing hhea table") }
        let unitsPerEm = ImageHeader.be16(head, 18)
        let macStyle = ImageHeader.be16(head, 44)
        var metrics = FontTableMetrics(
            unitsPerEm: unitsPerEm,
            ascender: s16(hhea, 4), descender: s16(hhea, 6), lineGap: s16(hhea, 8),
            averageWidth: 0, capHeight: nil, xHeight: nil, weight: 400, weightRange: nil,
            italic: macStyle & 2 != 0
        )
        var xAvgCharWidth: Int?
        if let os2 = t["OS/2"], os2.count >= 78 {
            xAvgCharWidth = s16(os2, 2)
            metrics.weight = ImageHeader.be16(os2, 4)
            let fsSelection = ImageHeader.be16(os2, 62)
            metrics.italic = metrics.italic || fsSelection & 1 != 0
            // USE_TYPO_METRICS (bit 7): browsers use the typo values instead of hhea.
            if fsSelection & 0x80 != 0 {
                metrics.ascender = s16(os2, 68)
                metrics.descender = s16(os2, 70)
                metrics.lineGap = s16(os2, 72)
            }
            if ImageHeader.be16(os2, 0) >= 2, os2.count >= 90 {
                metrics.xHeight = s16(os2, 86)
                metrics.capHeight = s16(os2, 88)
            }
        }
        if let fvar = t["fvar"], fvar.count >= 16 {
            let axesOffset = ImageHeader.be16(fvar, 4), axisCount = ImageHeader.be16(fvar, 8), axisSize = ImageHeader.be16(fvar, 10)
            for n in 0..<axisCount {
                let at = axesOffset + n * axisSize
                guard at + 20 <= fvar.count else { break }
                if fvar[at..<(at + 4)].elementsEqual("wght".utf8) {
                    // Fixed 16.16 values; weights are whole numbers.
                    let low = ImageHeader.be32(fvar, at + 4) >> 16, high = ImageHeader.be32(fvar, at + 12) >> 16
                    if low <= high { metrics.weightRange = low...high }
                }
            }
        }
        if let average = weightedAverageWidth(t) {
            metrics.averageWidth = average
        } else if let xAvgCharWidth {
            metrics.averageWidth = xAvgCharWidth
        } else {
            throw Failure(description: "cannot work out an average character width (no usable hmtx or OS/2 table)")
        }
        return metrics
    }

    static func s16(_ b: [UInt8], _ i: Int) -> Int { Int(Int16(bitPattern: UInt16(ImageHeader.be16(b, i)))) }

    /// English letter frequencies (per mille) for a–z, and the space between words. The same
    /// weighting produced the fallback fonts' widths, so the ratio is like for like.
    static let letterWeights: [(Character, Int)] = [
        (" ", 180), ("a", 82), ("b", 15), ("c", 28), ("d", 43), ("e", 127), ("f", 22), ("g", 20), ("h", 61),
        ("i", 70), ("j", 2), ("k", 8), ("l", 40), ("m", 24), ("n", 67), ("o", 75), ("p", 19), ("q", 1),
        ("r", 60), ("s", 63), ("t", 91), ("u", 28), ("v", 10), ("w", 24), ("x", 2), ("y", 20), ("z", 1),
    ]

    static func weightedAverageWidth(_ t: [String: [UInt8]]) -> Int? {
        guard let cmap = t["cmap"], let hmtx = t["hmtx"], let hhea = t["hhea"], let glyphFor = cmapLookup(cmap) else { return nil }
        let longMetrics = ImageHeader.be16(hhea, 34)
        guard longMetrics > 0, hmtx.count >= longMetrics * 4 else { return nil }
        func advance(_ glyph: Int) -> Int { ImageHeader.be16(hmtx, min(glyph, longMetrics - 1) * 4) }
        var total = 0, weights = 0
        for (character, weight) in letterWeights {
            guard let glyph = glyphFor(Int(character.unicodeScalars.first!.value)), glyph != 0 else { return nil }
            total += advance(glyph) * weight
            weights += weight
        }
        return (total + weights / 2) / weights
    }

    /// A code point → glyph lookup from the first Unicode subtable in format 4 or 12.
    static func cmapLookup(_ c: [UInt8]) -> ((Int) -> Int?)? {
        guard c.count >= 4 else { return nil }
        var candidates: [(rank: Int, offset: Int)] = []
        for n in 0..<ImageHeader.be16(c, 2) {
            let at = 4 + n * 8
            guard at + 8 <= c.count else { break }
            let platform = ImageHeader.be16(c, at), encoding = ImageHeader.be16(c, at + 2), offset = ImageHeader.be32(c, at + 4)
            let rank = switch (platform, encoding) {
            case (3, 10), (0, 4), (0, 6): 0
            case (3, 1), (0, 3), (0, 1), (0, 0): 1
            default: 9
            }
            if rank < 9, offset + 4 <= c.count { candidates.append((rank, offset)) }
        }
        for (_, offset) in candidates.sorted(by: { $0.rank < $1.rank }) {
            switch ImageHeader.be16(c, offset) {
            case 4:
                let segments = ImageHeader.be16(c, offset + 6) / 2
                let ends = offset + 14, starts = ends + segments * 2 + 2, deltas = starts + segments * 2, ranges = deltas + segments * 2
                guard ranges + segments * 2 <= c.count else { continue }
                return { code in
                    for s in 0..<segments where code <= ImageHeader.be16(c, ends + s * 2) {
                        let start = ImageHeader.be16(c, starts + s * 2)
                        guard code >= start else { return nil }
                        let delta = ImageHeader.be16(c, deltas + s * 2), rangeOffset = ImageHeader.be16(c, ranges + s * 2)
                        if rangeOffset == 0 { return (code + delta) & 0xFFFF }
                        let at = ranges + s * 2 + rangeOffset + (code - start) * 2
                        guard at + 2 <= c.count else { return nil }
                        let glyph = ImageHeader.be16(c, at)
                        return glyph == 0 ? nil : (glyph + delta) & 0xFFFF
                    }
                    return nil
                }
            case 12:
                let groups = ImageHeader.be32(c, offset + 12)
                guard offset + 16 + groups * 12 <= c.count else { continue }
                return { code in
                    for g in 0..<groups {
                        let at = offset + 16 + g * 12
                        let start = ImageHeader.be32(c, at), end = ImageHeader.be32(c, at + 4)
                        if code >= start && code <= end { return ImageHeader.be32(c, at + 8) + code - start }
                    }
                    return nil
                }
            default:
                continue
            }
        }
        return nil
    }
}

/// Brotli decompression for WOFF2: Apple's Compression framework on Apple platforms, and
/// the system libbrotli on Linux, loaded when a font is first read so sites without fonts
/// never need it.
enum Brotli {
    static func decompress(_ input: [UInt8], expectedSize: Int) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: max(1, expectedSize))
        #if canImport(Compression)
        let written = input.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                compression_decode_buffer(dst.baseAddress!, dst.count, src.baseAddress!, src.count, nil, COMPRESSION_BROTLI)
            }
        }
        guard written > 0 else { throw FontMetricsReader.Failure(description: "brotli decompression failed (Compression framework)") }
        return Array(output.prefix(written))
        #else
        typealias Decompress = @convention(c) (Int, UnsafePointer<UInt8>?, UnsafeMutablePointer<Int>?, UnsafeMutablePointer<UInt8>?) -> Int32
        var handle: UnsafeMutableRawPointer?
        for name in ["libbrotlidec.so.1", "libbrotlidec.so"] where handle == nil {
            handle = dlopen(name, RTLD_NOW)
        }
        guard let handle, let symbol = dlsym(handle, "BrotliDecoderDecompress") else {
            throw FontMetricsReader.Failure(description: "reading WOFF2 fonts needs libbrotli on Linux (apt install libbrotli1)")
        }
        let decompress = unsafeBitCast(symbol, to: Decompress.self)
        var size = output.count
        // BROTLI_DECODER_RESULT_SUCCESS is 1.
        let result = input.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                decompress(src.count, src.baseAddress, &size, dst.baseAddress)
            }
        }
        guard result == 1 else { throw FontMetricsReader.Failure(description: "brotli decompression failed (libbrotli result \(result))") }
        return Array(output.prefix(size))
        #endif
    }
}
