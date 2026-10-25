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
        // `swift package astro dev|build|preview|new`, and the tool behind it, which also
        // runs on its own: `swift run --package-path <this folder> swift-astro new my-site`.
        .plugin(name: "AstroCommand", targets: ["AstroCommand"]),
        .executable(name: "swift-astro", targets: ["SwiftAstroCLI"]),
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

        // A dependency-free HTTP/1.1 server on POSIX sockets for localhost only, behind the
        // tool's `preview` and the plugin's `dev`: it serves a built folder with its _headers
        // and _redirects applied the way Cloudflare Pages and Netlify do. SwiftAstro does not
        // depend on it, so sites never compile it (0.46 s of a cold compile on an M5 when it did).
        .target(name: "SwiftAstroHTTP"),

        // Project templates and the `swift-astro` tool (`new`, `preview`). The tool needs
        // no SwiftAstro or Elementary, so the command plugin builds quickly.
        .target(name: "SwiftAstroScaffold", resources: [.copy("Templates")]),
        .executableTarget(name: "SwiftAstroCLI", dependencies: ["SwiftAstroHTTP", "SwiftAstroScaffold"]),
        .plugin(
            name: "AstroCommand",
            capability: .command(
                intent: .custom(verb: "astro", description: "Develop, build, preview or create a swift-astro site: astro dev | build | preview | new <name>")
            ),
            dependencies: ["SwiftAstroCLI"]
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

        .testTarget(name: "SwiftAstroTests", dependencies: ["SwiftAstro", "SwiftAstroTesting", "SwiftAstroAssets", "SwiftAstroHTTP"]),
        .testTarget(
            name: "SwiftAstroToolingTests",
            // The tool is built first so the template tests can run it as a user would.
            dependencies: ["SwiftAstroHTTP", "SwiftAstroScaffold", "SwiftAstroCLI"]
        ),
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
