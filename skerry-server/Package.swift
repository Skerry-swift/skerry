// swift-tools-version: 6.2
import PackageDescription

// The Hummingbird 2 HTTP server for Skerry, kept out of the Skerry package so
// static-only sites never resolve or compile Hummingbird, SwiftNIO and their dependencies.
// A site that serves (`serve`, or on-demand routes in production) depends on both packages.
let package = Package(
    name: "skerry-server",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SkerryServer", targets: ["SkerryServer"]),
        .executable(name: "SampleSite", targets: ["SampleSite"]),
    ],
    dependencies: [
        .package(name: "skerry", path: ".."),
        .package(path: "../skerry-images"),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.27.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.4.0"),
    ],
    targets: [
        // `serve(_:host:port:)` and `ServerCommand.run(site)`, which is `SiteCommand` with
        // `serve` wired to Hummingbird.
        .target(
            name: "SkerryServer",
            dependencies: [
                .product(name: "Skerry", package: "skerry"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),

        // The sample site's executable: `build` and `serve`. Its pages are SampleSiteKit,
        // in ../Examples, where its tests also live.
        .executableTarget(
            name: "SampleSite",
            dependencies: [
                "SkerryServer",
                .product(name: "SampleSiteKit", package: "skerry"),
                .product(name: "Skerry", package: "skerry"),
                // The sample renders Image, so it encodes with libvips.
                .product(name: "SkerryImages", package: "skerry-images"),
            ],
            path: "Examples/SampleSite"
        ),

        // The sample site over real sockets, through Hummingbird.
        .testTarget(
            name: "SkerryServerTests",
            dependencies: [
                "SkerryServer",
                .product(name: "SampleSiteKit", package: "skerry"),
                .product(name: "SkerryActions", package: "skerry"),
                .product(name: "SkerryAssets", package: "skerry"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HummingbirdTesting", package: "hummingbird"),
            ]
        ),
    ]
)
