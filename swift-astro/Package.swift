// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "swift-astro",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SwiftAstroShared", targets: ["SwiftAstroShared"]),
        .library(name: "SwiftAstro", targets: ["SwiftAstro"]),
        .library(name: "SwiftAstroServer", targets: ["SwiftAstroServer"]),
        .library(name: "SwiftAstroTesting", targets: ["SwiftAstroTesting"]),
        .plugin(name: "SwiftAstroPlugin", targets: ["SwiftAstroPlugin"]),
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
        .target(name: "SwiftAstroShared"),

        // System zlib, for budget measurement where brotli is unavailable (Linux).
        .systemLibrary(name: "CZlib", path: "Sources/CZlib", providers: [.apt(["zlib1g-dev"])]),

        // Core and static build: pages, head and SEO, the static builder and the
        // socket-free SiteServer. No networking dependencies, so static sites compile fast.
        .target(
            name: "SwiftAstro",
            dependencies: [
                "SwiftAstroShared",
                "CZlib",
                .product(name: "Elementary", package: "elementary"),
            ]
        ),
        // The Hummingbird 2 HTTP server, for `serve` and on-demand routes in production.
        .target(
            name: "SwiftAstroServer",
            dependencies: [
                "SwiftAstro",
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ]
        ),
        .target(name: "SwiftAstroTesting", dependencies: ["SwiftAstro"]),

        // Build plugin: route tables, Public/ asset symbols, site typealiases, import check.
        .target(name: "SwiftAstroCodegenCore", dependencies: ["SwiftAstroShared"]),
        .executableTarget(name: "SwiftAstroCodegen", dependencies: ["SwiftAstroCodegenCore"]),
        .plugin(name: "SwiftAstroPlugin", capability: .buildTool(), dependencies: ["SwiftAstroCodegen"]),

        // Sample site.
        .target(
            name: "SampleShared",
            dependencies: ["SwiftAstroShared"],
            path: "Examples/SampleShared",
            exclude: ["routes.manifest"],
            plugins: ["SwiftAstroPlugin"]
        ),
        .target(
            name: "SampleSiteKit",
            dependencies: ["SampleShared", "SwiftAstro"],
            path: "Examples/SampleSiteKit",
            resources: [.copy("Public")],
            plugins: ["SwiftAstroPlugin"]
        ),
        .executableTarget(name: "SampleSite", dependencies: ["SampleSiteKit", "SwiftAstroServer"], path: "Examples/SampleSite"),

        .testTarget(name: "SwiftAstroTests", dependencies: ["SwiftAstro", "SwiftAstroTesting"]),
        .testTarget(
            name: "SwiftAstroCodegenTests",
            // SwiftAstro and the codegen tool are built first so the compile-check and
            // import-check tests can run against them.
            dependencies: ["SwiftAstroCodegenCore", "SwiftAstroShared", "SwiftAstro", "SwiftAstroCodegen"],
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "SampleSiteTests",
            dependencies: ["SampleSiteKit", "SampleShared", "SwiftAstro", "SwiftAstroTesting"],
            exclude: ["__Snapshots__"]
        ),
    ]
)
