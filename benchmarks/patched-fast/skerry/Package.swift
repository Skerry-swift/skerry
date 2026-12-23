// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "skerry",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SkerryShared", targets: ["SkerryShared"]),
        .library(name: "Skerry", targets: ["Skerry"]),
        .library(name: "SkerryTesting", targets: ["SkerryTesting"]),
        .plugin(name: "SkerryPlugin", targets: ["SkerryPlugin"]),
        .executable(name: "SampleSite", targets: ["SampleSite"]),
    ],
    dependencies: [
        .package(url: "https://github.com/elementary-swift/elementary.git", from: "0.8.2"),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.27.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.4.0"),
    ],
    targets: [
        // Shared module: types both the server and (later) the wasm client use.
        // No Foundation, so it stays usable under Embedded Swift.
        .target(name: "SkerryShared"),

        // System zlib, for budget measurement where brotli is unavailable (Linux).
        .systemLibrary(name: "CZlib", path: "Sources/CZlib", providers: [.apt(["zlib1g-dev"])]),

        // Server target: pages, head and SEO, static build, Hummingbird server.
        .target(
            name: "Skerry",
            dependencies: [
                "SkerryShared",
                "CZlib",
                .product(name: "Elementary", package: "elementary"),
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),
        .target(name: "SkerryTesting", dependencies: ["Skerry"]),

        // Build plugin: route tables, Public/ asset symbols, site typealiases, import check.
        .target(name: "SkerryCodegenCore", dependencies: ["SkerryShared"]),
        .executableTarget(name: "SkerryCodegen", dependencies: ["SkerryCodegenCore"]),
        .plugin(name: "SkerryPlugin", capability: .buildTool(), dependencies: ["SkerryCodegen"]),

        // Sample site.
        .target(
            name: "SampleShared",
            dependencies: ["SkerryShared"],
            path: "Examples/SampleShared",
            exclude: ["routes.manifest"],
            plugins: ["SkerryPlugin"]
        ),
        .target(
            name: "SampleSiteKit",
            dependencies: ["SampleShared", "Skerry"],
            path: "Examples/SampleSiteKit",
            resources: [.copy("Public")],
            plugins: ["SkerryPlugin"]
        ),
        .executableTarget(name: "SampleSite", dependencies: ["SampleSiteKit"], path: "Examples/SampleSite"),

        .testTarget(name: "SkerryTests", dependencies: ["Skerry", "SkerryTesting"]),
        .testTarget(
            name: "SkerryCodegenTests",
            // Skerry and the codegen tool are built first so the compile-check and
            // import-check tests can run against them.
            dependencies: ["SkerryCodegenCore", "SkerryShared", "Skerry", "SkerryCodegen"],
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "SampleSiteTests",
            dependencies: ["SampleSiteKit", "SampleShared", "Skerry", "SkerryTesting"],
            exclude: ["__Snapshots__"]
        ),
    ]
)
