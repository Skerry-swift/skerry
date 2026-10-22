// swift-tools-version: 6.2
import PackageDescription

// The Hummingbird 2 HTTP server for swift-astro, kept out of the swift-astro package so
// static-only sites never resolve or compile Hummingbird, SwiftNIO and their dependencies.
// A site that serves (`serve`, or on-demand routes in production) depends on both packages.
let package = Package(
    name: "swift-astro-server",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SwiftAstroServer", targets: ["SwiftAstroServer"]),
        .executable(name: "SampleSite", targets: ["SampleSite"]),
    ],
    dependencies: [
        .package(path: "../swift-astro"),
        .package(path: "../swift-astro-images"),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.27.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.4.0"),
    ],
    targets: [
        // `serve(_:host:port:)` and `ServerCommand.run(site)`, which is `SiteCommand` with
        // `serve` wired to Hummingbird.
        .target(
            name: "SwiftAstroServer",
            dependencies: [
                .product(name: "SwiftAstro", package: "swift-astro"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),

        // The sample site's executable: `build` and `serve`. Its pages are SampleSiteKit,
        // in ../swift-astro/Examples, where its tests also live.
        .executableTarget(
            name: "SampleSite",
            dependencies: [
                "SwiftAstroServer",
                .product(name: "SampleSiteKit", package: "swift-astro"),
                .product(name: "SwiftAstro", package: "swift-astro"),
                // The sample renders Image, so it encodes with libvips.
                .product(name: "SwiftAstroImages", package: "swift-astro-images"),
            ],
            path: "Examples/SampleSite"
        ),
    ]
)
