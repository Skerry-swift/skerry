// swift-tools-version: 6.4
import PackageDescription

// The sample site's executable: `build` and `serve`. Its pages are SampleSiteKit, beside this
// folder, and their tests are in the core package. A package of its own because it encodes
// images with skerry-images, which the core package must not depend on.
let package = Package(
    name: "sample-site",
    platforms: [.macOS(.v15)],
    dependencies: [
        // Examples/skerry links to the top of this repository. The path has to end in "skerry":
        // SwiftPM names a local package after its folder, and only the same name makes this
        // copy stand in for the one skerry-images asks for. SwiftPM warns that it did so.
        .package(path: "../skerry", traits: ["Server"]),
        .package(url: "https://github.com/Skerry-swift/skerry-images.git", .upToNextMinor(from: "0.1.0")),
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
