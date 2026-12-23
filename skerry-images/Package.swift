// swift-tools-version: 6.2
import PackageDescription

// Image encoding for Skerry with libvips, kept out of the Skerry package: SwiftPM
// evaluates a system library's pkg-config tree on every build of any package graph that
// declares it, built or not, which cost every site about 2 s per build. A site that renders
// `Image` depends on this package too and sets `site.imageEncoder = .libvips`.
let package = Package(
    name: "skerry-images",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SkerryImages", targets: ["SkerryImages"]),
    ],
    dependencies: [
        .package(name: "skerry", path: ".."),
    ],
    targets: [
        // libvips through pkg-config: `brew install vips`, or `apt install libvips-dev` with
        // `libheif-plugin-aomenc` for AVIF.
        .systemLibrary(
            name: "CVips", path: "Sources/CVips", pkgConfig: "vips",
            providers: [.brew(["vips"]), .apt(["libvips-dev", "libheif-plugin-aomenc"])]
        ),
        .target(
            name: "SkerryImages",
            dependencies: [
                "CVips",
                .product(name: "Skerry", package: "skerry"),
                .product(name: "SkerryAssets", package: "skerry"),
            ]
        ),
        .testTarget(
            name: "SkerryImagesTests",
            dependencies: [
                "SkerryImages",
                .product(name: "Skerry", package: "skerry"),
                .product(name: "SkerryAssets", package: "skerry"),
                .product(name: "SkerryTesting", package: "skerry"),
                .product(name: "SampleSiteKit", package: "skerry"),
            ]
        ),
    ]
)
