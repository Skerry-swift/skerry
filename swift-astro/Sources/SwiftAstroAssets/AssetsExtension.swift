import Foundation
import SwiftAstro

/// Images and fonts for a site, plugged into the core as a ``SiteExtension``. Sites that
/// use neither never import this module, so they don't compile it.
///
///     var site = Site(...)
///     site.fonts = [.brand]
///     site.imageEncoder = .libvips          // from SwiftAstroImages, package swift-astro-images
public struct AssetsExtension: SiteExtension {
    public var fonts: [FontFamily] = [] {
        didSet { fontFaces = FontFaces(fonts) }
    }
    var fontFaces = FontFaces([])
    public var images: ImageSettings = .standard
    public var imageEncoder: (any ImageEncoder)?
    /// Where encoded variants are cached; `build --image-cache <dir>` overrides it per build.
    public var imageCacheDirectory: URL = ImageCache.defaultDirectory

    public init() {}

    public var assets: [PublicAsset] {
        fontFaces.files + (fontFaces.stylesheet.map { [$0] } ?? [])
    }

    public var stylesheets: [PublicAsset] {
        fontFaces.stylesheet.map { [$0] } ?? []
    }

    public func head(for pageType: Any.Type) -> PageHead {
        guard let page = pageType as? any UsesFonts.Type else { return PageHead() }
        return fontFaces.head(for: page.fonts)
    }

    /// `image:image` locations for a page: its non-decorative images, the largest fallback
    /// variant of each, at most 1,000 (Google's limit per page).
    public func sitemapImages(for records: [any Sendable], baseURL: String) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for use in records.compactMap({ $0 as? ImageUse }) where !use.decorative {
            guard let variant = use.largestFallback, seen.insert(variant.href).inserted else { continue }
            out.append(baseURL + variant.href)
            if out.count == 1_000 { break }
        }
        return out
    }

    /// Encodes every variant the pages reference (or takes it from the cache), puts it in
    /// `_astro/images/`, and reports image weights for budgets: images on the critical path
    /// count toward the route's image budget, lazy ones are reported separately. Each counts
    /// as its largest variant in the best format, what a wide screen in a current browser loads.
    public func build(_ pages: [RenderedPageRecords], output: any BuildOutput, context: ExtensionBuildContext) async throws -> ExtensionBuildResult {
        var result = ExtensionBuildResult()
        let uses = pages.map { ($0.path, $0.records.compactMap { $0 as? ImageUse }) }
        var variants: [ImageVariant] = []
        var seen: Set<String> = []
        for (_, pageUses) in uses {
            for use in pageUses {
                for variant in use.variants where seen.insert(variant.fileName).inserted { variants.append(variant) }
            }
        }
        result.counters["images.variants"] = variants.count
        guard !variants.isEmpty else { return result }
        guard let imageEncoder else {
            let sources = Set(uses.flatMap { $0.1.map(\.asset.source) }).sorted()
            result.problems.append("pages render Image (\(sources.prefix(3).joined(separator: ", "))\(sources.count > 3 ? ", …" : "")) but the site has no image encoder; add SwiftAstroImages from the swift-astro-images package and set site.imageEncoder = .libvips")
            return result
        }
        var directory = imageCacheDirectory
        if let index = context.arguments.firstIndex(of: "--image-cache"), index + 1 < context.arguments.count {
            directory = URL(fileURLWithPath: context.arguments[index + 1], isDirectory: true)
        }
        let cache = ImageCache(directory: directory, encoder: imageEncoder)
        let encoded = try await cache.prepare(variants, concurrency: context.concurrency).encoded
        result.counters["images.encoded"] = encoded
        result.notes.append("Images: \(variants.count) variants, \(encoded) encoded, \(variants.count - encoded) from the cache (\(cache.directory.path))")

        // The first file creates the folder; the rest run on every core, since a fresh
        // output directory spends most of its time sharing files.
        let files = variants.map { (cache.file(for: $0), String($0.href.dropFirst())) }
        var sizes = [Result<Int, any Error>](repeating: .success(0), count: files.count)
        sizes[0] = Result { try output.link(files[0].0, to: files[0].1) }
        let chunks = max(1, context.concurrency) * 4
        sizes.withUnsafeMutableBufferPointer { buffer in
            let slots = DisjointSlots(buffer)
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                for i in stride(from: 1 + chunk, to: files.count, by: chunks) {
                    slots[i] = Result { try output.link(files[i].0, to: files[i].1) }
                }
            }
        }
        var bytes: [String: Int] = [:]
        for (variant, size) in zip(variants, sizes) { bytes[variant.href] = try size.get() }

        for case let (path?, pageUses) in uses {
            result.contributors[path] = pageUses.compactMap { use in
                guard let variant = use.largestModern, let size = bytes[variant.href] else { return nil }
                return RouteWeight.Contributor(kind: use.priority ? .image : .lazyImage, name: use.asset.source, size: ByteSize(bytes: size), uncompressed: size)
            }
        }
        return result
    }

    /// An image variant: from the built directory in production; in development, encoded
    /// through the cache the first time a rendered page's variant is requested.
    public func respond(to path: String, request: RequestInfo, context: ExtensionServeContext) async -> ServedResponse? {
        guard path.hasPrefix(ImageVariant.prefix) else { return nil }
        let name = String(path.dropFirst(ImageVariant.prefix.count))
        guard let format = ImageFormat.allCases.first(where: { name.hasSuffix("." + $0.fileExtension) }) else { return nil }
        var data: Data?
        if let prebuilt = context.prebuiltDirectory {
            data = try? Data(contentsOf: prebuilt.appending(path: String(path.dropFirst())))
        } else if let variant = ImageVariant.rendered.withLock({ $0[path] }), let imageEncoder {
            let cache = ImageCache(directory: imageCacheDirectory, encoder: imageEncoder)
            do {
                try await cache.prepare([variant], concurrency: 1)
                data = try Data(contentsOf: cache.file(for: variant))
            } catch {
                FileHandle.standardError.write(Data("swift-astro: \(path): \(error)\n".utf8))
                return ServedResponse(status: 500, headers: [("Content-Type", "text/plain; charset=utf-8"), ("Cache-Control", "no-store")], body: Data("Internal Server Error".utf8))
            }
        }
        // Unknown variants fall through to the site's not-found page.
        guard let data else { return nil }
        // Variant names hash the source and settings, so the name is a strong validator.
        let etag = "\"" + name + "\""
        let headers = [("Content-Type", format.mimeType), ("ETag", etag)] + context.assetHeaders
        if request.header("if-none-match") == etag {
            return ServedResponse(status: 304, headers: headers.filter { $0.0 != "Content-Type" }, body: Data())
        }
        return ServedResponse(status: 200, headers: headers, body: data)
    }
}

extension Site {
    var assetsExtension: AssetsExtension { siteExtension(AssetsExtension.self) ?? AssetsExtension() }

    /// Font families, written as one `@font-face` stylesheet linked from every page.
    public var fonts: [FontFamily] {
        get { assetsExtension.fonts }
        set { var value = assetsExtension; value.fonts = newValue; setSiteExtension(value) }
    }

    /// Formats, widths, quality and AVIF effort for `Image` variants.
    public var images: ImageSettings {
        get { assetsExtension.images }
        set { var value = assetsExtension; value.images = newValue; setSiteExtension(value) }
    }

    /// Encodes `Image` variants in the static build and the development server: `.libvips`
    /// from SwiftAstroImages. A site that renders an `Image` without one fails to build.
    public var imageEncoder: (any ImageEncoder)? {
        get { assetsExtension.imageEncoder }
        set { var value = assetsExtension; value.imageEncoder = newValue; setSiteExtension(value) }
    }

    /// Where encoded image variants are cached between builds.
    public var imageCacheDirectory: URL {
        get { assetsExtension.imageCacheDirectory }
        set { var value = assetsExtension; value.imageCacheDirectory = newValue; setSiteExtension(value) }
    }
}

/// Disjoint-index writes from `concurrentPerform`: each iteration owns its own slots.
private struct DisjointSlots<Element>: @unchecked Sendable {
    let base: UnsafeMutableBufferPointer<Element>
    init(_ base: UnsafeMutableBufferPointer<Element>) { self.base = base }
    subscript(i: Int) -> Element {
        get { base[i] }
        nonmutating set { base[i] = newValue }
    }
}
