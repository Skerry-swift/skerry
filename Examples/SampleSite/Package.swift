// swift-tools-version: 6.2
import PackageDescription

// The sample site's executable: `build` and `serve`. Its pages are SampleSiteKit, beside this
// folder, and their tests are in the core package. A package of its own because it encodes
// images with skerry-images, which the core package must not depend on.
let package = Package(
    name: "sample-site",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "skerry", path: "../..", traits: ["Server"]),
        .package(path: "../../skerry-images"),
    ],
    targets: [
        .executableTarget(
            name: "SampleSite",
            dependencies: [
                .product(name: "Skerry", package: "skerry"),
                .product(name: "SkerryServer", package: "skerry"),
                .product(name: "SampleSiteKit", package: "skerry"),
                .product(name: "SkerryImages", package: "skerry-images"),
            ]
        ),
    ]
)
