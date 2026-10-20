// swift-tools-version: 6.2
import PackageDescription

// The swift-astro side of the phase 1 benchmark: a 5,000-post Markdown blog.
//
// SWIFT_ASTRO_PATH picks the swift-astro checkout. The default is the real package; the
// benchmark runs set ../patched/swift-astro, because the real package crashes on more than
// ~4,090 pages (see ../RESULTS.md, "swift-astro gaps").
let swiftAstroPath = Context.environment["SWIFT_ASTRO_PATH"] ?? "../../swift-astro"

let package = Package(
    name: "swift-site",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: swiftAstroPath),
        // Markdown: cmark-gfm, the C CommonMark + GFM reference implementation (phase 1
        // has no Markdown collection loader, so the benchmark brings its own).
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.8.0"),
    ],
    targets: [
        .target(
            name: "BlogShared",
            dependencies: [.product(name: "SwiftAstroShared", package: "swift-astro")],
            exclude: ["routes.manifest"],
            plugins: [.plugin(name: "SwiftAstroPlugin", package: "swift-astro")]
        ),
        .executableTarget(
            name: "BlogSite",
            dependencies: [
                "BlogShared",
                .product(name: "SwiftAstro", package: "swift-astro"),
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
            ],
            resources: [.copy("Public")],
            plugins: [.plugin(name: "SwiftAstroPlugin", package: "swift-astro")]
        ),
    ]
)
