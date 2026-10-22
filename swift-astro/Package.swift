// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "swift-astro",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SwiftAstroShared", targets: ["SwiftAstroShared"]),
        .library(name: "SwiftAstro", targets: ["SwiftAstro"]),
        .library(name: "SwiftAstroTesting", targets: ["SwiftAstroTesting"]),
        // Image and Font, for sites with an Assets/ folder. Sites without assets don't import
        // it, so they don't compile it; encoding with libvips is in ../swift-astro-images.
        .library(name: "SwiftAstroAssets", targets: ["SwiftAstroAssets"]),
        .plugin(name: "SwiftAstroPlugin", targets: ["SwiftAstroPlugin"]),
        // The sample site's pages, for the SampleSite executable in ../swift-astro-server
        // and the libvips tests in ../swift-astro-images.
        .library(name: "SampleSiteKit", targets: ["SampleSiteKit", "SampleShared"]),
    ],
    // The Hummingbird server is a separate package, ../swift-astro-server, so static-only
    // sites never resolve Hummingbird's dependency graph. The libvips encoder is another,
    // ../swift-astro-images, so sites without images never evaluate libvips' pkg-config.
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

        // Image, Font, the encoded-variant cache and their build and server steps, plugged
        // into the core as a SiteExtension.
        .target(
            name: "SwiftAstroAssets",
            dependencies: ["SwiftAstro", .product(name: "Elementary", package: "elementary")]
        ),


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
            dependencies: ["SampleShared", "SwiftAstro", "SwiftAstroAssets"],
            path: "Examples/SampleSiteKit",
            resources: [.copy("Public"), .copy("Assets")],
            plugins: ["SwiftAstroPlugin"]
        ),

        .testTarget(name: "SwiftAstroTests", dependencies: ["SwiftAstro", "SwiftAstroTesting", "SwiftAstroAssets"]),
        .testTarget(
            name: "SwiftAstroCodegenTests",
            // SwiftAstro and the codegen tool are built first so the compile-check and
            // import-check tests can run against them.
            dependencies: ["SwiftAstroCodegenCore", "SwiftAstroShared", "SwiftAstro", "SwiftAstroCodegen"],
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "SampleSiteTests",
            dependencies: ["SampleSiteKit", "SampleShared", "SwiftAstro", "SwiftAstroTesting", "SwiftAstroAssets"],
            exclude: ["__Snapshots__"]
        ),
    ]
)
