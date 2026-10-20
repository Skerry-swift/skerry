// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "swift-astro",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SwiftAstroShared", targets: ["SwiftAstroShared"]),
        .library(name: "SwiftAstro", targets: ["SwiftAstro"]),
        .library(name: "SwiftAstroTesting", targets: ["SwiftAstroTesting"]),
        .plugin(name: "SwiftAstroPlugin", targets: ["SwiftAstroPlugin"]),
        // The sample site's pages, for the SampleSite executable in ../swift-astro-server.
        .library(name: "SampleSiteKit", targets: ["SampleSiteKit"]),
    ],
    // The Hummingbird server is a separate package, ../swift-astro-server, so static-only
    // sites never resolve Hummingbird's dependency graph.
    dependencies: [
        .package(url: "https://github.com/elementary-swift/elementary.git", from: "0.8.2"),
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
        .target(name: "SwiftAstroTesting", dependencies: ["SwiftAstro"]),

        // Build plugin: route tables, Public/ asset symbols, site typealiases, import check.
        .target(name: "SwiftAstroCodegenCore", dependencies: ["SwiftAstroShared"]),
        .executableTarget(name: "SwiftAstroCodegen", dependencies: ["SwiftAstroCodegenCore"]),
        .plugin(name: "SwiftAstroPlugin", capability: .buildTool(), dependencies: ["SwiftAstroCodegen"]),

        // Sample site. Its executable, which serves, is in ../swift-astro-server.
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
