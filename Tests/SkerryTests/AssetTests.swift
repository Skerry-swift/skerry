import Foundation
@testable import Skerry
@testable import SkerryAssets
import SkerryTesting
import Testing

// Symbols as the build plugin would generate them. The placeholder encoder never reads the
// source, so any existing file will do.
private let anyFile = URL(fileURLWithPath: #filePath)

extension ImageAsset {
    static let testHero = ImageAsset(source: "hero.jpg", format: .jpeg, width: 2000, height: 1000, hasAlpha: false, contentHash: "aaaaaaaaaa", url: anyFile)
    static let testPhoto = ImageAsset(source: "posts/Photo One.png", format: .png, width: 800, height: 600, hasAlpha: true, contentHash: "bbbbbbbbbb", url: anyFile)
    static let testIcon = ImageAsset(source: "icon.gif", format: .gif, width: 300, height: 300, hasAlpha: true, contentHash: "cccccccccc", url: anyFile)
}

extension FontFile {
    static let testRegular = FontFile(
        source: "Fonts/Test-Regular.woff2", contentHash: "dddddddddd",
        metrics: FontMetrics(unitsPerEm: 1000, ascender: 1036, descender: -335, lineGap: 0, averageWidth: 453, weight: 400, weightRange: nil, italic: false),
        url: anyFile
    )
    static let testVariable = FontFile(
        source: "Fonts/Test-Variable.woff2", contentHash: "eeeeeeeeee",
        metrics: FontMetrics(unitsPerEm: 2048, ascender: 1900, descender: -500, lineGap: 0, averageWidth: 1000, weight: 400, weightRange: 100...900, italic: false),
        url: anyFile
    )
}

extension FontFamily {
    static let testSerif = FontFamily(provider: .local([.file(.testRegular)]), name: "Test Serif", fallbacks: [.serif])
    static let testSans = FontFamily(provider: .local([.file(.testVariable)]), name: "Test Sans 2", fallbacks: [.systemUI, .sansSerif])
    static let notInSite = FontFamily(provider: .local([.file(.testRegular)]), name: "Elsewhere")
}

struct GalleryPage: PrerenderedPage, UsesFonts {
    struct Config: Sendable {
        var fonts: [FontUse] = [.testSerif.preload(weights: [400])]
    }
    @TaskLocal static var config = Config()
    static var fonts: [FontUse] { config.fonts }

    var meta: PageMeta<TestRoute> { PageMeta(title: "Gallery", description: "Images") }
    var content: some HTML {
        Heading("Gallery")
        Image(.testHero, alt: "The hero", priority: true)
        Image(.testPhoto, alt: "A photo")
        Image(decorative: .testIcon)
    }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> GalleryPage { GalleryPage() }
}

func makeGallerySite(encoder: (any ImageEncoder)? = PlaceholderImageEncoder(), budgets: Budgets<TestRoute> = .standard, cache: URL? = nil, url: String = "https://test.example") -> Site<TestRoute> {
    var site = Site(
        name: "Gallery", url: url, publisher: .organization(name: "Test Org", logo: "/logo.png"),
        pages: [GalleryPage.self], page: { _ in GalleryPage.self }, layout: TestLayout(), notFound: TestStatus(),
        budgets: budgets
    )
    site.fonts = [.testSerif, .testSans]
    site.imageEncoder = encoder
    if let cache { site.imageCacheDirectory = cache }
    return site
}

private func temporary(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)")
}

@Suite("Image markup")
struct ImageMarkupTests {
    @Test func imagesAndFontsUnderABasePath() async throws {
        let html = try await render(.home, in: makeGallerySite(url: "https://user.github.io/repo"))
        #expect(html.contains(#"<source type="image/avif" srcset="/repo/_skerry/images/hero-640."#))
        #expect(html.contains(#"<img src="/repo/media/posts/photo-one.png"#))
        #expect(html.contains(#"<link rel="stylesheet" href="/repo/_skerry/fonts."#))
        #expect(!html.contains(#""/_skerry/"#) && !html.contains(#" /_skerry/"#))
    }

    @Test func heroLazyAndDecorative() async throws {
        let html = try await render(.home, in: makeGallerySite())
        // The hero: eager, high priority, every candidate width below its own plus its own.
        let hero = try #require(html.firstRange(of: "<picture><source type=\"image/avif\" srcset=\"/_skerry/images/hero-640.").map { String(html[$0.lowerBound...].prefix(while: { $0 != "\n" })) })
        #expect(hero.contains("hero-1920.") && hero.contains(" 2000w\""))
        #expect(!hero.contains("2560w"))
        #expect(html.contains(#"sizes="100vw" alt="The hero" width="2000" height="1000" fetchpriority="high"></picture>"#))
        // The photo: lazy with sizes="auto", a PNG fallback since the source is a PNG.
        #expect(html.contains(#"<source type="image/webp" srcset="/_skerry/images/photo-one-640."#))
        #expect(html.contains(#"640w, /_skerry/images/photo-one-800."#))
        #expect(html.contains(#"sizes="auto, 100vw" alt="A photo" width="800" height="600" loading="lazy" decoding="async">"#))
        #expect(html.contains(#"<img src="/media/posts/photo-one.png" srcset="#))
        // The decorative GIF: alt="", one width (it is smaller than every candidate), PNG fallback.
        #expect(html.contains(#"alt="" width="300" height="300" loading="lazy""#))
        #expect(html.contains("icon-300.") && !html.contains("icon-640."))
        #expect(!html.contains("image/gif"))
    }

    @Test func sourcesForDarkModeAndNarrowWindows() async throws {
        struct Sources: PageContent {
            var meta: PageMeta<TestRoute> { PageMeta(title: "t", description: "d", image: SocialImage(.testHero, alt: "Card")) }
            var content: some HTML {
                Image(.testPhoto, alt: "A photo", sources: [.dark(.testHero), .narrower(than: .rem(40), .testIcon, dark: .testHero)])
            }
        }
        let page = try await SiteRenderer(site: makeGallerySite()).render(content: Sources(), at: nil)
        let media = page.html.matches(of: #/media="([^"]*)" type="image/avif"/#).map { String($0.1) }
        #expect(media == ["(width < 40rem) and (prefers-color-scheme: dark)", "(width < 40rem)", "(prefers-color-scheme: dark)"])
        #expect(page.html.contains(#"srcset="/_skerry/images/icon-300."#))
        // Every conditional source comes before the main image's own.
        let main = try #require(page.html.firstRange(of: #"<source type="image/avif" srcset="/_skerry/images/photo-one-"#))
        #expect(page.html.ranges(of: "media=\"(").allSatisfy { $0.lowerBound < main.lowerBound })
        #expect(page.html.contains(#"<meta property="og:image" content="https://test.example/_skerry/images/hero-1200."#))
        #expect(page.html.contains(#"<meta property="og:image:width" content="1200"><meta property="og:image:height" content="600">"#))
    }

    /// Variant names hash the source and the settings, never the encoder, so the HTML is
    /// the same on every machine.
    @Test func variantNamesArePinned() {
        let variant = ImageVariant(asset: .testHero, width: 640, format: .avif, quality: 50, effort: 4)
        #expect(variant.href == "/_skerry/images/hero-640.\(SHA256.hex(Array("aaaaaaaaaa:640:avif:50:4".utf8)).prefix(10)).avif")
        #expect(variant.href == "/_skerry/images/hero-640.3dbb2ef979.avif")
        #expect(ImageVariant(asset: .testHero, width: 640, format: .avif, quality: 60, effort: 4).href != variant.href)
        #expect(ImageVariant(asset: .testHero, width: 640, format: .jpeg, quality: 75, effort: 0).href.hasSuffix(".jpg"))
    }

    @Test func widthsFollowTheSourceAndTheAuthor() {
        let settings = ImageSettings.standard
        #expect(settings.widths(for: .testHero, requested: nil) == [640, 960, 1280, 1920, 2000])
        #expect(settings.widths(for: .testIcon, requested: nil) == [300])
        let huge = ImageAsset(source: "huge.jpg", format: .jpeg, width: 6000, height: 4000, hasAlpha: false, contentHash: "ffffffffff", url: nil)
        #expect(settings.widths(for: huge, requested: nil) == [640, 960, 1280, 1920, 2560])
        #expect(settings.widths(for: .testHero, requested: [400, 3000, 400]) == [400, 2000])
    }

    @Test func fallbackFormats() {
        #expect(ImageAsset.testHero.fallbackFormat == .jpeg)
        #expect(ImageAsset.testPhoto.fallbackFormat == .png)
        #expect(ImageAsset.testIcon.fallbackFormat == .png)
        let alphaWebP = ImageAsset(source: "a.webp", format: .webp, width: 10, height: 10, hasAlpha: true, contentHash: "0", url: nil)
        #expect(alphaWebP.fallbackFormat == .png)
    }
}

@Suite("Fonts")
struct FontTests {
    @Test func stylesheetHasFacesFallbacksAndVariables() throws {
        let css = FontFaces.css(for: [.testSerif, .testSans])
        #expect(css.contains("""
        @font-face {
          font-family: "Test Serif";
          src: url("fonts/Test-Regular.dddddddddd.woff2") format("woff2");
          font-weight: 400;
          font-style: normal;
          font-display: swap;
        }
        """))
        // 453/1000 against Times New Roman's 830/2048: 111.78%; 1.036 / 1.1178 = 92.69%.
        #expect(css.contains("""
        @font-face {
          font-family: "Test Serif fallback";
          src: local("Times New Roman");
          size-adjust: 111.78%;
          ascent-override: 92.69%;
          descent-override: 29.97%;
          line-gap-override: 0.00%;
        }
        """))
        // A variable font gets its weight range, and system-ui falls back to Arial's metrics.
        #expect(css.contains("font-weight: 100 900;"))
        #expect(css.contains(#"src: local("Arial");"#))
        #expect(css.contains(#"--font-test-serif: "Test Serif", "Test Serif fallback", serif;"#))
        #expect(css.contains(#"--font-test-sans-2: "Test Sans 2", "Test Sans 2 fallback", system-ui, sans-serif;"#))
        #expect(FontFamily.testSans.cssValue == "var(--font-test-sans-2)")
    }

    @Test func percentagesPrintTheSameEverywhere() {
        #expect(FontFaces.percent(1) == "100.00%")
        #expect(FontFaces.percent(0.0505) == "5.05%")
        #expect(FontFaces.percent(1.234567) == "123.46%")
        #expect(FontFaces.percent(0) == "0.00%")
    }

    @Test func pagesPreloadTheirFontsAndLinkTheStylesheet() async throws {
        let site = makeGallerySite()
        let html = try await render(.home, in: site)
        let stylesheet = try #require(site.assetsExtension.fontFaces.stylesheet)
        #expect(html.contains(#"<link rel="preload" href="/_skerry/fonts/Test-Regular.dddddddddd.woff2" as="font" type="font/woff2" crossorigin="anonymous">"#))
        #expect(html.contains(#"<link rel="stylesheet" href="\#(stylesheet.href)" integrity="\#(stylesheet.integrity)" crossorigin="anonymous">"#))
        #expect(site.allAssets.contains(stylesheet) && site.allAssets.contains(FontFile.testVariable.asset))
        // A variable file covers any weight in its range.
        let variable = try await GalleryPage.$config.withValue(.init(fonts: [.testSans.preload(weights: [650])])) {
            try await render(.home, in: site)
        }
        #expect(variable.contains("Test-Variable.eeeeeeeeee.woff2\" as=\"font\""))
    }

    @Test func unknownFamiliesAndMissingWeightsFailTheBuild() async throws {
        for (fonts, message) in [
            ([FontUse.notInSite], "uses font family Elsewhere, which is not in site.fonts"),
            ([FontUse.testSerif.preload(weights: [700])], "preloads Test Serif 700 normal, but the family has no file for it"),
            ([FontUse.testSerif.preload(weights: [400], style: .italic)], "preloads Test Serif 400 italic"),
        ] {
            let out = temporary("fonts-dist")
            defer { try? FileManager.default.removeItem(at: out) }
            let builder = StaticBuilder(site: makeGallerySite(cache: temporary("fonts-cache")), outputDirectory: out)
            let error = await #expect(throws: SiteBuildError.self) {
                try await GalleryPage.$config.withValue(.init(fonts: fonts)) { try await builder.build() }
            }
            #expect(error?.problems.contains { $0.contains(message) } == true, "\(error?.problems ?? [])")
        }
    }
}

@Suite("Images in the static build")
struct ImageBuildTests {
    @Test func variantsAreEncodedCachedAndLinked() async throws {
        let out = temporary("images-dist"), cache = temporary("images-cache")
        defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: cache) }
        let builder = StaticBuilder(site: makeGallerySite(cache: cache), outputDirectory: out)
        let report = try await builder.build()
        // hero: 5 widths, photo: 2, icon: 1; three formats each.
        #expect(report.counters["images.variants"] == 24 && report.counters["images.encoded"] == 24)
        let images = try FileManager.default.contentsOfDirectory(atPath: out.appending(path: "_skerry/images").path)
        #expect(images.count == 24)
        let hero = try #require(images.first { $0.hasPrefix("hero-2000.") && $0.hasSuffix(".avif") })
        #expect(try String(contentsOf: out.appending(path: "_skerry/images/\(hero)"), encoding: .utf8) == "placeholder avif 2000w q50\n")
        #expect(FileManager.default.fileExists(atPath: out.appending(path: "_skerry/fonts/Test-Regular.dddddddddd.woff2").path))

        // The second build encodes nothing and rewrites nothing.
        let again = try await builder.build()
        #expect(again.counters["images.variants"] == 24 && again.counters["images.encoded"] == 0)
        #expect(again.removedFiles.isEmpty)

        // Budgets: the hero is on the critical path, the photo and icon are lazy, the font preload is a request.
        let weight = try #require(report.weights.first)
        #expect(weight.images.bytes == "placeholder avif 2000w q50\n".utf8.count)
        #expect(weight.lazyImages.bytes == "placeholder avif 800w q50\n".utf8.count + "placeholder avif 300w q50\n".utf8.count)
        #expect(weight.contributors.contains { $0.name == "fonts/Test-Regular.woff2" })

        // The sitemap lists the largest fallback of each non-decorative image.
        let sitemap = try String(contentsOf: out.appending(path: "sitemap.xml"), encoding: .utf8)
        #expect(sitemap.contains(#"xmlns:image="http://www.google.com/schemas/sitemap-image/1.1""#))
        #expect(sitemap.contains("<image:image><image:loc>https://test.example/media/hero.jpg"))
        #expect(sitemap.contains("/media/posts/photo-one.png") && !sitemap.contains("icon"))
    }

    @Test func sitesWithoutImagesKeepThePlainSitemap() async throws {
        let out = temporary("plain-dist")
        defer { try? FileManager.default.removeItem(at: out) }
        let report = try await StaticBuilder(site: makeTestSite(), outputDirectory: out).build()
        #expect(report.counters["images.variants"] == nil)
        let sitemap = try String(contentsOf: out.appending(path: "sitemap.xml"), encoding: .utf8)
        #expect(!sitemap.contains("xmlns:image"))
        #expect(!FileManager.default.fileExists(atPath: out.appending(path: "_skerry/images").path))
    }

    /// Built, not only rendered: what sources and social images name is encoded, and only
    /// what a visitor can download counts against the page.
    @Test func sourcesAndSocialImagesAreEncoded() async throws {
        let out = temporary("sources-dist"), cache = temporary("sources-cache")
        defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: cache) }
        var site = makeTestSite(pages: [SourcesPage.self])
        site.imageEncoder = PlaceholderImageEncoder()
        site.imageCacheDirectory = cache
        let report = try await StaticBuilder(site: site, outputDirectory: out).build()
        // The icon and its dark hero, three formats each, and the photo as the social image.
        let images = try FileManager.default.contentsOfDirectory(atPath: out.appending(path: "_skerry/images").path)
        #expect(images.count == 3 + 15 + 1)
        #expect(images.contains { $0.hasPrefix("photo-one-800.") && $0.hasSuffix(".png") })
        let weight = try #require(report.weights.first)
        #expect(weight.lazyImages.bytes == "placeholder avif 2000w q50\n".utf8.count)
        #expect(weight.images.bytes == 0)
    }

    @Test func imagesWithoutAnEncoderFailTheBuild() async throws {
        let out = temporary("no-encoder")
        defer { try? FileManager.default.removeItem(at: out) }
        let error = await #expect(throws: SiteBuildError.self) {
            try await StaticBuilder(site: makeGallerySite(encoder: nil), outputDirectory: out).build()
        }
        #expect(error?.problems.contains { $0.contains("the site has no image encoder; add SkerryImages from the skerry-images package and set site.imageEncoder = .libvips") } == true)
    }

    @Test func aHeavyHeroGoesOverTheImageBudget() async throws {
        let out = temporary("budget-dist"), cache = temporary("budget-cache")
        defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: cache) }
        let builder = StaticBuilder(site: makeGallerySite(budgets: Budgets(default: Budget(images: ByteSize(bytes: 10))), cache: cache), outputDirectory: out)
        let error = await #expect(throws: SiteBuildError.self) { try await builder.build() }
        #expect(error?.problems.contains { $0.contains("images") } == true, "\(error?.problems ?? [])")
    }

    struct FailingEncoder: ImageEncoder {
        var identity: String { "failing-1" }
        func encode(source: URL, width: Int, outputs: [ImageOutput]) throws {
            try Data("partial".utf8).write(to: outputs[0].file)
            throw SiteBuildError(["corrupt data"])
        }
    }

    @Test func encoderFailuresNameTheImageAndLeaveNoPartialFiles() async throws {
        let out = temporary("failing-dist"), cache = temporary("failing-cache")
        defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: cache) }
        let builder = StaticBuilder(site: makeGallerySite(encoder: FailingEncoder(), cache: cache), outputDirectory: out)
        let error = await #expect(throws: SiteBuildError.self) { try await builder.build() }
        #expect(error?.problems.contains { $0.contains("Assets/hero.jpg at 640px:") && $0.contains("corrupt data") } == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.appending(path: "failing-1").path).isEmpty)
    }
}

struct SourcesPage: PrerenderedPage {
    var meta: PageMeta<TestRoute> { PageMeta(title: "Sources", description: "Images", image: SocialImage(.testPhoto, alt: "Card")) }
    var content: some HTML {
        Heading("Sources")
        Image(.testIcon, alt: "An icon", sources: [.dark(.testHero)])
    }
    static func routes(in site: Site<TestRoute>) -> [TestRoute] { [.home] }
    static func load(_ route: TestRoute, in context: PrerenderContext<TestRoute>) -> SourcesPage { SourcesPage() }
}

@Suite("AVIF effort")
struct AVIFEffortTests {
    /// Tests are debug builds, so the automatic effort is 0; an explicit setting wins, and
    /// SKERRY_AVIF_EFFORT (when set for the test run) wins over both.
    @Test func debugBuildsUseEffortZeroUnlessSet() {
        let override = ProcessInfo.processInfo.environment["SKERRY_AVIF_EFFORT"].flatMap(Int.init)
        #expect(ImageSettings.standard.resolvedAVIFEffort(stage: .production) == (override ?? 0))
        #expect(ImageSettings.standard.resolvedAVIFEffort(stage: .development) == (override ?? 0))
        #expect(ImageSettings(avifEffort: 6).resolvedAVIFEffort(stage: .production) == (override ?? 6))
    }

    /// The effort is in every AVIF variant's name, so a debug build and a release build never
    /// share cached files or URLs.
    @Test func theEffortIsPartOfTheVariantName() async throws {
        let quick = ImageVariant(asset: .testHero, width: 640, format: .avif, quality: 50, effort: 0)
        let slow = ImageVariant(asset: .testHero, width: 640, format: .avif, quality: 50, effort: 4)
        #expect(quick.fileName != slow.fileName)
        let html = try await render(.home, in: makeGallerySite())
        let effort = ImageSettings.standard.resolvedAVIFEffort(stage: .production)
        #expect(html.contains(ImageVariant(asset: .testHero, width: 640, format: .avif, quality: 50, effort: effort).href))
        var site = makeGallerySite()
        site.images = ImageSettings(avifEffort: 9)
        let explicit = try await render(.home, in: site)
        #expect(explicit.contains(ImageVariant(asset: .testHero, width: 640, format: .avif, quality: 50, effort: ProcessInfo.processInfo.environment["SKERRY_AVIF_EFFORT"].flatMap(Int.init) ?? 9).href))
    }
}

@Suite("Assets as an extension")
struct AssetsExtensionTests {
    /// A site that renders Image without ever setting up the assets extension gets a
    /// build error naming the fix, not silently missing files.
    @Test func imageWithoutTheExtensionFailsTheBuild() async throws {
        let out = temporary("no-extension")
        defer { try? FileManager.default.removeItem(at: out) }
        let site = Site(
            name: "Gallery", url: "https://test.example", publisher: .organization(name: "Test Org", logo: "/logo.png"),
            pages: [GalleryPage.self], page: { _ in GalleryPage.self }, layout: TestLayout(), notFound: TestStatus()
        )
        #expect(site.extensions.isEmpty)
        let error = await #expect(throws: SiteBuildError.self) {
            try await GalleryPage.$config.withValue(.init(fonts: [])) { try await StaticBuilder(site: site, outputDirectory: out).build() }
        }
        #expect(error?.problems.contains { $0.contains("renders Image(.hero) but the site has no image encoder") } == true, "\(error?.problems ?? [])")
    }

    @Test func settingsLiveInOneExtension() {
        var site = makeGallerySite()
        #expect(site.extensions.count == 1)
        site.images = ImageSettings(widths: [800])
        site.fonts = [.testSerif]
        #expect(site.extensions.count == 1)
        #expect(site.images.widths == [800] && site.fonts.map(\.name) == ["Test Serif"])
        #expect(site.allAssets.contains(FontFile.testRegular.asset) && !site.allAssets.contains(FontFile.testVariable.asset))
    }
}

@Suite("Images and fonts on the server")
struct ImageServerTests {
    @Test func developmentServerEncodesOnRequest() async throws {
        let cache = temporary("dev-cache")
        defer { try? FileManager.default.removeItem(at: cache) }
        let server = SiteServer(site: makeGallerySite(cache: cache))
        let page = String(decoding: await server.respond(method: "GET", path: "/").body, as: UTF8.self)
        let href = try #require(page.firstRange(of: #"/_skerry/images/photo-one-640\.[0-9a-f]{10}\.webp"#.regex))
        let response = await server.respond(method: "GET", path: String(page[href]))
        #expect(response.status == 200)
        #expect(response.header("Content-Type") == "image/webp")
        #expect(String(decoding: response.body, as: UTF8.self) == "placeholder webp 640w q75\n")
        #expect(response.header("Cache-Control")?.contains("immutable") == true)
        let etag = try #require(response.header("ETag"))
        #expect(await server.respond(method: "GET", path: String(page[href]), headers: ["If-None-Match": etag]).status == 304)
        #expect(await server.respond(method: "GET", path: "/_skerry/images/never-640.0000000000.webp").status == 404)

        let css = await server.respond(method: "GET", path: try #require(makeGallerySite().assetsExtension.fontFaces.stylesheet).href)
        #expect(css.status == 200 && css.header("Content-Type") == "text/css; charset=utf-8")
    }

    @Test func productionServerServesTheBuiltVariants() async throws {
        let out = temporary("prod-dist"), cache = temporary("prod-cache")
        defer { try? FileManager.default.removeItem(at: out); try? FileManager.default.removeItem(at: cache) }
        let builder = StaticBuilder(site: makeGallerySite(cache: cache), outputDirectory: out)
        try await builder.build()
        let server = try SiteServer(site: makeGallerySite(encoder: nil), prebuilt: out)
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: out.appending(path: "_skerry/images").path).first { $0.hasSuffix(".jpg") })
        let response = await server.respond(method: "GET", path: "/_skerry/images/" + name)
        #expect(response.status == 200 && response.header("Content-Type") == "image/jpeg")
        #expect(await server.respond(method: "GET", path: "/_skerry/images/missing-1.0000000000.jpg").status == 404)
    }
}

private extension String {
    /// A regex for `firstRange(of:)`.
    var regex: Regex<Substring> { try! Regex(self) }
}
