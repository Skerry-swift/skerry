import Elementary
import Foundation
import Skerry
import Synchronization

/// A raster image from a target's `Assets/` folder. The build plugin generates one symbol
/// per file (`ImageAsset.hero`) with its intrinsic size and content hash, so a missing
/// image is a compile error and every `<img>` gets `width` and `height` for free.
public struct ImageAsset: Sendable, Hashable {
    /// Path inside `Assets/`, for example `hero.jpg`.
    public let source: String
    public let format: ImageFormat
    /// Displayed size in pixels, after EXIF orientation.
    public let width: Int
    public let height: Int
    public let hasAlpha: Bool
    public let contentHash: String
    /// The original file inside the target's resource bundle.
    public let url: URL?

    public init(source: String, format: ImageFormat, width: Int, height: Int, hasAlpha: Bool, contentHash: String, url: URL?) {
        self.source = source
        self.format = format
        self.width = width
        self.height = height
        self.hasAlpha = hasAlpha
        self.contentHash = contentHash
        self.url = url
    }

    /// The format every browser decodes, behind the modern ones in `<picture>`: JPEG for
    /// photos, PNG for images that are PNG or GIF already (they may have transparency).
    public var fallbackFormat: ImageFormat {
        switch format {
        case .png, .gif: .png
        case .webp: hasAlpha ? .png : .jpeg
        default: .jpeg
        }
    }

    /// File name without folders or extension, made URL-safe, for variant names.
    var stem: String {
        let name = ((source as NSString).lastPathComponent as NSString).deletingPathExtension
        let cleaned = name.lowercased().map { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII ? $0 : "-" }
        return String(cleaned).split(separator: "-").joined(separator: "-")
    }
}

/// The images of one target's `Assets/` folder, as the build plugin writes them: one line
/// per image (path, format, width, height, transparency, content hash, tab-separated) in a
/// single string. Generated symbols index into it, so a folder of thousands of images
/// compiles as one string literal instead of thousands of initializer calls.
public struct ImageAssetTable: Sendable {
    public let images: [ImageAsset]

    public init(_ table: String, bundle: Bundle) {
        images = table.split(separator: "\n").map { line in
            let field = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            precondition(field.count == 6, "malformed generated image table line: \(line)")
            return ImageAsset(
                source: field[0], format: ImageFormat(rawValue: field[1]) ?? .jpeg,
                width: Int(field[2]) ?? 0, height: Int(field[3]) ?? 0, hasAlpha: field[4] == "1",
                contentHash: field[5], url: bundle.url(forResource: "Assets/" + field[0], withExtension: nil)
            )
        }
    }
}

public enum ImageFormat: String, Sendable, Hashable, CaseIterable {
    case avif, webp, jpeg, png, gif

    public var mimeType: String { "image/" + rawValue }
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
}

/// Site-wide image settings: which formats and widths the build writes, and at what quality.
/// Changing any of them changes the variant URLs, so caches and CDNs never serve stale bytes.
public struct ImageSettings: Sendable, Hashable {
    /// Formats offered ahead of the fallback in `<picture>`, best first.
    public var formats: [ImageFormat]
    /// Candidate widths; an image gets those below its own width, plus its own width.
    public var widths: [Int]
    public var quality: [ImageFormat: Int]
    /// libvips' AVIF effort, 0 (fastest) to 9 (smallest). `nil`, the default, picks by build:
    /// 0 in debug builds and on the development stage, 4 in release builds for staging and
    /// production. The `SKERRY_AVIF_EFFORT` environment variable overrides both. The
    /// effort is part of every AVIF variant's name, so efforts never share cached files.
    public var avifEffort: Int?

    public init(formats: [ImageFormat] = [.avif, .webp], widths: [Int] = [640, 960, 1280, 1920, 2560],
                quality: [ImageFormat: Int] = [.avif: 50, .webp: 75, .jpeg: 75], avifEffort: Int? = nil) {
        self.formats = formats
        self.widths = widths.sorted()
        self.quality = quality
        self.avifEffort = avifEffort
    }

    public static var standard: Self { ImageSettings() }

    /// The AVIF effort for a build on `stage`.
    public func resolvedAVIFEffort(stage: Stage?) -> Int {
        if let override = ProcessInfo.processInfo.environment["SKERRY_AVIF_EFFORT"].flatMap(Int.init) {
            return override
        }
        if let avifEffort { return avifEffort }
        #if DEBUG
        return 0
        #else
        return stage == .development ? 0 : 4
        #endif
    }

    /// The widths to write for `asset`, or for an author's own list.
    func widths(for asset: ImageAsset, requested: [Int]?) -> [Int] {
        if let requested {
            let fitting = Set(requested.map { min($0, asset.width) }.filter { $0 > 0 })
            return fitting.isEmpty ? [asset.width] : fitting.sorted()
        }
        var result = widths.filter { $0 < asset.width }
        if asset.width <= (widths.last ?? asset.width) || result.isEmpty { result.append(min(asset.width, widths.last ?? asset.width)) }
        return result
    }
}

/// One encoded file: an image at one width in one format.
public struct ImageVariant: Sendable, Hashable {
    public let asset: ImageAsset
    public let width: Int
    public let format: ImageFormat
    public let quality: Int
    /// AVIF effort; zero for other formats.
    public let effort: Int

    /// The file name, from the source's content hash and every encoding setting but the
    /// encoder's version, so the same source and settings give the same URL on every machine.
    public let fileName: String

    init(asset: ImageAsset, width: Int, format: ImageFormat, quality: Int, effort: Int) {
        self.asset = asset
        self.width = width
        self.format = format
        self.quality = quality
        self.effort = effort
        let key = "\(asset.contentHash):\(width):\(format.rawValue):\(quality):\(effort)"
        self.fileName = "\(asset.stem)-\(width).\(SHA256.hex(Array(key.utf8)).prefix(10)).\(format.fileExtension)"
    }

    /// `/_skerry/images/hero-1280.1a2b3c4d5e.avif`
    public var href: String { ImageVariant.prefix + fileName }

    static let prefix = "/_skerry/images/"

    /// Variants rendered by this process, so the development server can encode one when
    /// the browser asks for it.
    static let rendered = Mutex<[String: ImageVariant]>([:])
}

/// What the build needs to know about one `Image` on a page.
public struct ImageUse: Sendable {
    public let asset: ImageAsset
    public let variants: [ImageVariant]
    /// Eager and `fetchpriority="high"`: on the critical path for budgets.
    public let priority: Bool
    public let decorative: Bool
    /// The variants of each of the image's sources. A browser loads one of these instead.
    public var alternates: [[ImageVariant]] = []
    /// Where an indexable image is served and listed: its largest fallback variant, at an
    /// address that stays when the file is edited.
    public var permanentPath: String?

    var permanentVariant: ImageVariant? {
        permanentPath == nil ? nil : largestFallback
    }

    /// Every variant the page references.
    var allVariants: [ImageVariant] {
        variants + alternates.flatMap { $0 }
    }

    /// The largest variant in the best format: what a wide screen in a current browser loads.
    var largestModern: ImageVariant? {
        Self.largestModern(of: variants)
    }

    static func largestModern(of variants: [ImageVariant]) -> ImageVariant? {
        let best = variants.first?.format
        return variants.filter { $0.format == best }.max { $0.width < $1.width }
    }

    /// The largest fallback variant, for the image sitemap.
    var largestFallback: ImageVariant? {
        variants.filter { $0.format == asset.fallbackFormat }.max { $0.width < $1.width }
    }
}

/// A page's social image from `Assets/`: encoded with the page's images, but not something a
/// visitor downloads, so budgets and the image sitemap leave it out.
struct SocialImageUse: Sendable {
    let variant: ImageVariant
}

extension SocialImage {
    /// A social image from `Assets/`, 1200 pixels wide or the image's own width if smaller,
    /// as JPEG or PNG, which every crawler reads.
    public init(_ asset: ImageAsset, alt: String) {
        let width = min(asset.width, 1200), format = asset.fallbackFormat
        let quality = format == .png ? 0 : ImageSettings.standard.quality[format] ?? 75
        let variant = ImageVariant(asset: asset, width: width, format: format, quality: quality, effort: 0)
        ImageVariant.rendered.withLock { $0[variant.href] = variant }
        self.init(url: variant.href, alt: alt, width: width, height: max(1, (asset.height * width + asset.width / 2) / asset.width))
        record = SocialImageUse(variant: variant)
    }
}

/// Encodes image variants during the static build and the development server. The
/// framework's own encoder is libvips, in the `skerry-images` package, which a site
/// adds only when it uses images: `site.imageEncoder = .libvips`.
public protocol ImageEncoder: Sendable {
    /// The encoder and its version, for example `libvips-8.18.7`. Cached files are kept per
    /// identity, so upgrading the encoder re-encodes; it is not part of any URL.
    var identity: String { get }

    /// Resizes `source` to `width` pixels wide and writes each output file.
    func encode(source: URL, width: Int, outputs: [ImageOutput]) throws
}

public struct ImageOutput: Sendable {
    public let format: ImageFormat
    public let quality: Int
    /// AVIF effort; ignored by other formats.
    public let effort: Int
    public let file: URL

    public init(format: ImageFormat, quality: Int, effort: Int, file: URL) {
        self.format = format
        self.quality = quality
        self.effort = effort
        self.file = file
    }
}

/// A responsive image from `Assets/`: `<picture>` with AVIF and WebP sources and a JPEG or
/// PNG `<img>` fallback, a `srcset` per format, and the intrinsic `width` and `height`.
///
///     Image(.hero, alt: "The harbour at dawn", priority: true)  // eager, fetchpriority="high"
///     Image(.diagram, alt: "How a build runs")                   // lazy, sizes="auto"
///     Image(decorative: .divider)                                 // alt=""
///
/// `sources:` shows another image in dark mode or in a narrow window, each resized like the
/// first:
///
///     Image(.hero, alt: "The harbour", sources: [
///         .narrower(than: .rem(40), .heroCrop),
///         .dark(.heroDark),
///     ])
///
/// Lazy images get `sizes="auto, 100vw"`, so the browser picks a width from the laid-out
/// size; browsers without `auto` read `100vw`. Pass `sizes:` when the layout is known.
public struct Image: HTML, Sendable {
    /// An image shown instead of the main one while its condition holds. A narrow window
    /// wins over dark mode; give the crop its own `dark:` image for both. `.dark` follows the
    /// system's setting, not a theme switch of the page's own.
    public struct Source: Sendable {
        let asset: ImageAsset
        let condition: ScreenCondition
        var darkAsset: ImageAsset?

        /// Shown in dark mode.
        public static func dark(_ asset: ImageAsset) -> Source {
            Source(asset: asset, condition: ScreenCondition(below: nil, dark: true))
        }

        /// Shown in a window narrower than `width`, and `dark` there in dark mode.
        public static func narrower(than width: Length, _ asset: ImageAsset, dark: ImageAsset? = nil) -> Source {
            Source(asset: asset, condition: ScreenCondition(below: width, dark: false), darkAsset: dark)
        }
    }

    let asset: ImageAsset
    let alt: String
    let decorative: Bool
    let priority: Bool
    let sizes: String?
    let widths: [Int]?
    let sources: [Source]
    var indexable = true

    /// An indexable image, as they are by default, is served at a permanent `/media/` address
    /// and listed in the sitemap. `indexable: false` leaves it out.
    public init(_ asset: ImageAsset, alt: String, priority: Bool = false, sizes: String? = nil, widths: [Int]? = nil, sources: [Source] = [], indexable: Bool = true) {
        precondition(!alt.trimmingCharacters(in: .whitespaces).isEmpty, "Image alt text is empty; use Image(decorative:) for images that carry no meaning")
        self.init(asset: asset, alt: alt, decorative: false, priority: priority, sizes: sizes, widths: widths, sources: sources)
        self.indexable = indexable
    }

    /// An image that adds nothing for screen-reader users: `alt=""`, and no sitemap entry.
    public init(decorative asset: ImageAsset, priority: Bool = false, sizes: String? = nil, widths: [Int]? = nil, sources: [Source] = []) {
        self.init(asset: asset, alt: "", decorative: true, priority: priority, sizes: sizes, widths: widths, sources: sources)
    }

    private init(asset: ImageAsset, alt: String, decorative: Bool, priority: Bool, sizes: String?, widths: [Int]?, sources: [Source]) {
        self.asset = asset
        self.alt = alt
        self.decorative = decorative
        self.priority = priority
        self.sizes = sizes
        self.widths = widths
        self.sources = sources
    }

    /// Every variant of one asset, and a `srcset` per format.
    private func encodings(of asset: ImageAsset, settings: ImageSettings, effort: Int) -> (formats: [ImageFormat], variants: [ImageVariant], srcsets: [ImageFormat: String]) {
        let widths = settings.widths(for: asset, requested: self.widths)
        let fallback = asset.fallbackFormat
        let formats = settings.formats.filter { $0 != fallback && $0 != .gif } + [fallback]
        var variants: [ImageVariant] = []
        var srcsets: [ImageFormat: String] = [:]
        for format in formats {
            let quality = settings.quality[format] ?? 75
            let row = widths.map { ImageVariant(asset: asset, width: $0, format: format, quality: format == .png ? 0 : quality, effort: format == .avif ? effort : 0) }
            variants += row
            srcsets[format] = row.map { "\(PageRendering.href($0.href)) \($0.width)w" }.joined(separator: ", ")
        }
        return (formats, variants, srcsets)
    }

    public var body: some HTML<HTMLTag.picture> {
        let assets = PageRendering.siteExtension(AssetsExtension.self)
        // With the extension set, its build step reports a missing encoder once per build.
        if assets == nil, PageRendering.stage != nil {
            PageRendering.problem("renders Image(.\(asset.stem)) but the site has no image encoder; add SkerryImages from the skerry-images package and set site.imageEncoder = .libvips")
        }
        let settings = assets?.images ?? .standard
        let effort = settings.resolvedAVIFEffort(stage: PageRendering.stage)
        let fallback = asset.fallbackFormat
        let (formats, variants, srcsets) = encodings(of: asset, settings: settings, effort: effort)
        let all = sources.flatMap { source in
            (source.darkAsset.map { [Source(asset: $0, condition: ScreenCondition(below: source.condition.below, dark: true))] } ?? []) + [source]
        }
        let alternates = ScreenCondition.ordered(all, by: \.condition).map { (source: $0, encodings: encodings(of: $0.asset, settings: settings, effort: effort)) }
        var use = ImageUse(asset: asset, variants: variants, priority: priority, decorative: decorative)
        use.alternates = alternates.map(\.encodings.variants)
        // `src` is what search engines index. Browsers with srcset keep to the hashed files.
        var address: String?
        if indexable && !decorative, let variant = use.largestFallback {
            let path = PermanentFile.path(for: asset.source, extension: variant.format.fileExtension)
            use.permanentPath = path
            address = path
            ImageVariant.rendered.withLock { $0[path] = variant }
            PageRendering.record(PermanentFile(path: path, identity: variant.fileName))
        }
        ImageVariant.rendered.withLock { registry in
            for variant in use.allVariants where registry[variant.href] == nil { registry[variant.href] = variant }
        }
        PageRendering.record(use)
        // Else the largest fallback at or under 1280 pixels, for browsers without srcset.
        let src = address ?? (variants.filter { $0.format == fallback }.last { $0.width <= 1280 } ?? variants.first { $0.format == fallback }!).href
        let sizesValue = priority ? (sizes ?? "100vw") : "auto, " + (sizes ?? "100vw")
        return picture {
            // Before the main image's own sources, or those would match first.
            for alternate in alternates {
                for format in alternate.encodings.formats {
                    source(
                        .custom(name: "media", value: alternate.source.condition.media), .custom(name: "type", value: format.mimeType),
                        .custom(name: "srcset", value: alternate.encodings.srcsets[format]!), .custom(name: "sizes", value: sizesValue),
                        .custom(name: "width", value: String(alternate.source.asset.width)), .custom(name: "height", value: String(alternate.source.asset.height))
                    )
                }
            }
            for format in formats.dropLast() {
                source(.custom(name: "type", value: format.mimeType), .custom(name: "srcset", value: srcsets[format]!), .custom(name: "sizes", value: sizesValue))
            }
            if priority {
                img(
                    .src(PageRendering.href(src)), .custom(name: "srcset", value: srcsets[fallback]!), .custom(name: "sizes", value: sizesValue),
                    .alt(alt), .custom(name: "width", value: String(asset.width)), .custom(name: "height", value: String(asset.height)),
                    .custom(name: "fetchpriority", value: "high")
                )
            } else {
                img(
                    .src(PageRendering.href(src)), .custom(name: "srcset", value: srcsets[fallback]!), .custom(name: "sizes", value: sizesValue),
                    .alt(alt), .custom(name: "width", value: String(asset.width)), .custom(name: "height", value: String(asset.height)),
                    .custom(name: "loading", value: "lazy"), .custom(name: "decoding", value: "async")
                )
            }
        }
    }
}
