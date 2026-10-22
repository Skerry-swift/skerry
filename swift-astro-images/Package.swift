// swift-tools-version: 6.2
import PackageDescription

// Image encoding for swift-astro with libvips, kept out of the swift-astro package: SwiftPM
// evaluates a system library's pkg-config tree on every build of any package graph that
// declares it, built or not, which cost every site about 2 s per build. A site that renders
// `Image` depends on this package too and sets `site.imageEncoder = .libvips`.
let package = Package(
    name: "swift-astro-images",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SwiftAstroImages", targets: ["SwiftAstroImages"]),
    ],
    dependencies: [
        .package(path: "../swift-astro"),
    ],
    targets: [
        // libvips through pkg-config: `brew install vips`, or `apt install libvips-dev` with
        // `libheif-plugin-aomenc` for AVIF.
        .systemLibrary(
            name: "CVips", path: "Sources/CVips", pkgConfig: "vips",
            providers: [.brew(["vips"]), .apt(["libvips-dev", "libheif-plugin-aomenc"])]
        ),
        .target(
            name: "SwiftAstroImages",
            dependencies: [
                "CVips",
                .product(name: "SwiftAstro", package: "swift-astro"),
                .product(name: "SwiftAstroAssets", package: "swift-astro"),
            ]
        ),
        .testTarget(
            name: "SwiftAstroImagesTests",
            dependencies: [
                "SwiftAstroImages",
                .product(name: "SwiftAstro", package: "swift-astro"),
                .product(name: "SwiftAstroAssets", package: "swift-astro"),
                .product(name: "SwiftAstroTesting", package: "swift-astro"),
                .product(name: "SampleSiteKit", package: "swift-astro"),
            ]
        ),
    ]
)
