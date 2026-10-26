import Foundation
import SwiftAstro

/// Metrics from a font's tables, in font units, read by the build plugin.
public struct FontMetrics: Sendable, Hashable {
    public let unitsPerEm: Int
    /// The line-box metrics browsers use (`hhea`, or `OS/2` typo values with USE_TYPO_METRICS).
    public let ascender: Int
    public let descender: Int
    public let lineGap: Int
    /// Width of an average lowercase letter or space, weighted by English letter frequency.
    public let averageWidth: Int
    public let weight: Int
    /// The `wght` axis of a variable font.
    public let weightRange: ClosedRange<Int>?
    public let italic: Bool

    public init(unitsPerEm: Int, ascender: Int, descender: Int, lineGap: Int, averageWidth: Int, weight: Int, weightRange: ClosedRange<Int>?, italic: Bool) {
        self.unitsPerEm = unitsPerEm
        self.ascender = ascender
        self.descender = descender
        self.lineGap = lineGap
        self.averageWidth = averageWidth
        self.weight = weight
        self.weightRange = weightRange
        self.italic = italic
    }
}

/// A WOFF2 file from a target's `Assets/` folder. The build plugin generates one symbol per
/// file (`FontFile.fontsBrandRegular`) with its metrics, so fallbacks are computed without
/// opening the file at build time.
public struct FontFile: Sendable, Hashable {
    /// Path inside `Assets/`, for example `Fonts/Brand-Regular.woff2`.
    public let source: String
    public let contentHash: String
    public let metrics: FontMetrics
    public let url: URL?

    public init(source: String, contentHash: String, metrics: FontMetrics, url: URL?) {
        self.source = source
        self.contentHash = contentHash
        self.metrics = metrics
        self.url = url
    }

    /// The file as served: `/_astro/fonts/Brand-Regular.1a2b3c4d5e.woff2`.
    public var asset: PublicAsset {
        PublicAsset(source: "fonts/" + (source as NSString).lastPathComponent, contentHash: contentHash, integrity: "", url: url)
    }
}

/// Generic families: a fallback name cannot be misspelled, and each maps to a common local
/// font whose metrics the fallback face is matched against.
public enum GenericFontFamily: String, Sendable, Hashable {
    case systemUI = "system-ui"
    case sansSerif = "sans-serif"
    case serif
    case monospace

    /// The local font the metric-matched fallback face uses, as Astro and Next.js do.
    var metricFont: (name: String, metrics: FontMetrics) {
        switch self {
        case .systemUI, .sansSerif: ("Arial", Self.arial)
        case .serif: ("Times New Roman", Self.timesNewRoman)
        case .monospace: ("Courier New", Self.courierNew)
        }
    }

    // Read from the macOS copies of these fonts with the plugin's own reader, so the
    // average widths use the same letter weighting as the site's fonts.
    static let arial = FontMetrics(unitsPerEm: 2048, ascender: 1854, descender: -434, lineGap: 67, averageWidth: 915, weight: 400, weightRange: nil, italic: false)
    static let timesNewRoman = FontMetrics(unitsPerEm: 2048, ascender: 1825, descender: -443, lineGap: 87, averageWidth: 830, weight: 400, weightRange: nil, italic: false)
    static let courierNew = FontMetrics(unitsPerEm: 2048, ascender: 1705, descender: -615, lineGap: 0, averageWidth: 1229, weight: 400, weightRange: nil, italic: false)
}

public enum FontStyle: String, Sendable, Hashable {
    case normal, italic
}

/// A font family the site serves, declared once and used by symbol:
///
///     extension FontFamily {
///         static let brand = FontFamily(
///             provider: .local([.file(.fontsBrandRegular), .file(.fontsBrandBold)]),
///             name: "Brand", fallbacks: [.serif]
///         )
///     }
///     site.fonts = [.brand]
///     struct PostPage: PrerenderedPage, UsesFonts { static let fonts: [FontUse] = [.brand.preload(weights: [400])] }
///
/// The build writes one stylesheet with an `@font-face` per file, a metric-matched fallback
/// face (`size-adjust` and ascent, descent and line-gap overrides computed from the font's
/// tables) and `--font-brand` holding the whole stack.
public struct FontFamily: Sendable, Hashable {
    public enum Provider: Sendable, Hashable {
        /// Files from the site's `Assets/`. Downloaded providers come with
        /// `swift package astro fetch`.
        case local([Face])
    }

    public struct Face: Sendable, Hashable {
        public let file: FontFile
        public let weight: Int
        public let weightRange: ClosedRange<Int>?
        public let style: FontStyle

        /// A file whose weight and style default to what its tables say.
        public static func file(_ file: FontFile, weight: Int? = nil, style: FontStyle? = nil) -> Face {
            Face(file: file, weight: weight ?? file.metrics.weight, weightRange: weight == nil ? file.metrics.weightRange : nil,
                 style: style ?? (file.metrics.italic ? .italic : .normal))
        }

        func covers(_ weight: Int) -> Bool {
            weightRange.map { $0.contains(weight) } ?? (self.weight == weight)
        }
    }

    public let name: String
    public let provider: Provider
    public let fallbacks: [GenericFontFamily]
    /// Weights a page that uses this family preloads; set with ``preload(weights:style:)``.
    public private(set) var preloads: [Int] = []
    public private(set) var preloadStyle: FontStyle = .normal

    public init(provider: Provider, name: String, fallbacks: [GenericFontFamily] = [.sansSerif]) {
        precondition(!name.isEmpty && !name.contains(where: { "\"\\\n<>;{}".contains($0) }), "Font family names cannot be empty or contain quotes, backslashes or CSS punctuation: \(name)")
        precondition(!fallbacks.isEmpty, "\(name) needs at least one generic fallback")
        self.name = name
        self.provider = provider
        self.fallbacks = fallbacks
    }

    public var faces: [Face] {
        switch provider {
        case .local(let faces): faces
        }
    }

    /// The font files, for social cards and other build steps that render text.
    public var files: [FontFile] { faces.map(\.file) }

    /// `--font-brand`, from the family name.
    public var cssVariable: String {
        let words = name.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) })
        return "--font-" + words.joined(separator: "-")
    }

    /// `var(--font-brand)`, for inline styles and author CSS written from Swift.
    public var cssValue: String { "var(\(cssVariable))" }

    /// This family on a page, preloading the files for `weights` in `style`.
    public func preload(weights: [Int], style: FontStyle = .normal) -> FontUse {
        var copy = self
        copy.preloads = weights
        copy.preloadStyle = style
        return copy
    }

    /// The face a browser would use for `weight` and `style`, if the family has one.
    func face(weight: Int, style: FontStyle) -> Face? {
        faces.first { $0.style == style && $0.covers(weight) }
    }

    /// The face the fallback is matched against: upright and nearest to 400.
    var regularFace: Face? {
        faces.min { a, b in
            let da = (a.style == .normal ? 0 : 10_000) + (a.covers(400) ? 0 : abs(a.weight - 400))
            let db = (b.style == .normal ? 0 : 10_000) + (b.covers(400) ? 0 : abs(b.weight - 400))
            return da < db
        }
    }

    public static func == (a: Self, b: Self) -> Bool { a.name == b.name && a.provider == b.provider && a.fallbacks == b.fallbacks }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

/// A family as a page uses it: `.brand`, or `.brand.preload(weights: [400])`.
public typealias FontUse = FontFamily

/// A page that uses fonts from `site.fonts`. Every page links the font stylesheet; a page
/// that conforms also preloads the files its `fonts` ask for, and the build checks that each
/// family is in `site.fonts` and each preloaded weight has a file.
///
///     struct PostPage: PrerenderedPage, UsesFonts {
///         static let fonts: [FontUse] = [.brand.preload(weights: [400])]
///     }
public protocol UsesFonts {
    static var fonts: [FontUse] { get }
}

/// The `@font-face` stylesheet for a site's families, built once per `Site`.
struct FontFaces: Sendable {
    let families: [FontFamily]
    let stylesheet: PublicAsset?

    init(_ families: [FontFamily]) {
        self.families = families
        let names = families.map(\.name)
        precondition(Set(names).count == names.count, "site.fonts lists a family name twice: \(names)")
        guard !families.isEmpty else { stylesheet = nil; return }
        stylesheet = PublicAsset(source: "fonts.css", contents: Data(Self.css(for: families).utf8))
    }

    /// Every font file, served from `/_astro/fonts/`.
    var files: [PublicAsset] {
        var seen: Set<String> = []
        return families.flatMap(\.files).map(\.asset).filter { seen.insert($0.href).inserted }
    }

    static func css(for families: [FontFamily]) -> String {
        var out = "/* Generated by swift-astro from site.fonts. */\n"
        var variables: [String] = []
        for family in families {
            for face in family.faces {
                let weight = face.weightRange.map { "\($0.lowerBound) \($0.upperBound)" } ?? String(face.weight)
                out += """
                @font-face {
                  font-family: "\(family.name)";
                  src: url("\(face.file.asset.href.dropFirst("/_astro/".count))") format("woff2");
                  font-weight: \(weight);
                  font-style: \(face.style.rawValue);
                  font-display: swap;
                }

                """
            }
            var stack = ["\"\(family.name)\""]
            if let regular = family.regularFace {
                let fallback = family.fallbacks[0].metricFont
                let m = regular.file.metrics, f = fallback.metrics
                let sizeAdjust = (Double(m.averageWidth) / Double(m.unitsPerEm)) / (Double(f.averageWidth) / Double(f.unitsPerEm))
                func share(_ units: Int) -> String { percent(Double(abs(units)) / Double(m.unitsPerEm) / sizeAdjust) }
                out += """
                @font-face {
                  font-family: "\(family.name) fallback";
                  src: local("\(fallback.name)");
                  size-adjust: \(percent(sizeAdjust));
                  ascent-override: \(share(m.ascender));
                  descent-override: \(share(m.descender));
                  line-gap-override: \(share(m.lineGap));
                }

                """
                stack.append("\"\(family.name) fallback\"")
            }
            stack += family.fallbacks.map(\.rawValue)
            variables.append("  \(family.cssVariable): \(stack.joined(separator: ", "));\n")
        }
        return out + ":root {\n" + variables.joined() + "}\n"
    }

    /// `1.1178…` → `111.78%`, rounded with integers so every platform prints the same text.
    static func percent(_ ratio: Double) -> String {
        let hundredths = Int((ratio * 10_000).rounded())
        let fraction = hundredths % 100
        return "\(hundredths / 100).\(fraction < 10 ? "0" : "")\(fraction)%"
    }

    /// Preload links for a page's fonts, or the problems with them.
    func head(for uses: [FontUse]) -> PageHead {
        var assets: [PublicAsset] = []
        var problems: [String] = []
        for use in uses {
            guard let family = families.first(where: { $0.name == use.name }) else {
                problems.append("uses font family \(use.name), which is not in site.fonts")
                continue
            }
            for weight in use.preloads {
                guard let face = family.face(weight: weight, style: use.preloadStyle) else {
                    problems.append("preloads \(use.name) \(weight) \(use.preloadStyle.rawValue), but the family has no file for it")
                    continue
                }
                let asset = face.file.asset
                if !assets.contains(asset) { assets.append(asset) }
            }
        }
        return PageHead(preloads: assets.map { Preload($0, as: "font", crossOrigin: true) }, problems: problems)
    }
}
