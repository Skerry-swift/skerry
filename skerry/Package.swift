// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "skerry",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SkerryShared", targets: ["SkerryShared"]),
        .library(name: "Skerry", targets: ["Skerry"]),
        .library(name: "SkerryTesting", targets: ["SkerryTesting"]),
        // Image and Font, for sites with an Assets/ folder. Sites without assets don't import
        // it, so they don't compile it; encoding with libvips is in ../skerry-images.
        .library(name: "SkerryAssets", targets: ["SkerryAssets"]),
        // Form, Action and Session, for sites whose on-demand pages take form posts.
        .library(name: "SkerryActions", targets: ["SkerryActions"]),
        .plugin(name: "SkerryPlugin", targets: ["SkerryPlugin"]),
        // `swift run skerry dev|build|preview` in a project, and
        // `swift run --package-path <this folder> skerry new my-site` outside one. A tool,
        // not a command plugin: declaring one cost every site 0.33-0.40 s per no-op build.
        .executable(name: "skerry", targets: ["SkerryCLI"]),
        // The sample site's pages, for the SampleSite executable in ../skerry-server
        // and the libvips tests in ../skerry-images.
        .library(name: "SampleSiteKit", targets: ["SampleSiteKit", "SampleShared"]),
    ],
    // The Hummingbird server is a separate package, ../skerry-server, so static-only
    // sites never resolve Hummingbird's dependency graph. The libvips encoder is another,
    // ../skerry-images, so sites without images never evaluate libvips' pkg-config.
    dependencies: [
        .package(url: "https://github.com/elementary-swift/elementary.git", from: "0.8.2"),
    ],
    targets: [
        // Shared module: types both the server and (later) the wasm client use.
        // No Foundation, so it stays usable under Embedded Swift.
        .target(name: "SkerryShared"),

        // System zlib, for budget measurement where brotli is unavailable (Linux).
        .systemLibrary(name: "CZlib", path: "Sources/CZlib", providers: [.apt(["zlib1g-dev"])]),

        // Core and static build: pages, head and SEO, the static builder and the
        // socket-free SiteServer. No networking dependencies, so static sites compile fast.
        .target(
            name: "Skerry",
            dependencies: [
                "SkerryShared",
                "CZlib",
                .product(name: "Elementary", package: "elementary"),
            ]
        ),
        .target(name: "SkerryTesting", dependencies: ["Skerry"]),

        // Image, Font, the encoded-variant cache and their build and server steps, plugged
        // into the core as a SiteExtension.
        .target(
            name: "SkerryAssets",
            dependencies: ["Skerry", .product(name: "Elementary", package: "elementary")]
        ),

        // Forms and actions: typed input and errors, signed sessions, CSRF and spam checks and
        // the form enhancer, plugged into the core as a SiteExtension.
        .target(
            name: "SkerryActions",
            dependencies: ["Skerry", .product(name: "Elementary", package: "elementary")]
        ),

        // A dependency-free HTTP/1.1 server on POSIX sockets for localhost only, behind the
        // tool's `preview` and `dev`: it serves a built folder with its _headers
        // and _redirects applied the way Cloudflare Pages and Netlify do. Skerry does not
        // depend on it, so sites never compile it (0.46 s of a cold compile on an M5 when it did).
        .target(name: "SkerryHTTP"),

        // Project templates and the `skerry` tool (`new`, `dev`, `build`, `preview`). The
        // tool needs no Skerry or Elementary, so `swift run skerry` starts quickly.
        .target(name: "SkerryScaffold", resources: [.copy("Templates")]),
        .executableTarget(name: "SkerryCLI", dependencies: ["SkerryHTTP", "SkerryScaffold"]),

        // Build plugin: route tables, Public/ asset symbols, site typealiases, import check.
        .target(name: "SkerryCodegenCore", dependencies: ["SkerryShared"]),
        .executableTarget(name: "SkerryCodegen", dependencies: ["SkerryCodegenCore"]),
        .plugin(name: "SkerryPlugin", capability: .buildTool(), dependencies: ["SkerryCodegen"]),

        // Sample site. Its executable, which serves, is in ../skerry-server.
        .target(
            name: "SampleShared",
            dependencies: ["SkerryShared"],
            path: "Examples/SampleShared",
            exclude: ["routes.manifest"],
            plugins: ["SkerryPlugin"]
        ),
        .target(
            name: "SampleSiteKit",
            dependencies: ["SampleShared", "Skerry", "SkerryAssets", "SkerryActions"],
            path: "Examples/SampleSiteKit",
            resources: [.copy("Public"), .copy("Assets")],
            plugins: ["SkerryPlugin"]
        ),

        .testTarget(name: "SkerryTests", dependencies: ["Skerry", "SkerryTesting", "SkerryAssets", "SkerryActions", "SkerryHTTP"]),
        .testTarget(
            name: "SkerryToolingTests",
            // The tool is built first so the template tests can run it as a user would.
            dependencies: ["SkerryHTTP", "SkerryScaffold", "SkerryCLI"]
        ),
        .testTarget(
            name: "SkerryCodegenTests",
            // Skerry and the codegen tool are built first so the compile-check and
            // import-check tests can run against them.
            dependencies: ["SkerryCodegenCore", "SkerryShared", "Skerry", "SkerryCodegen"],
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "SampleSiteTests",
            dependencies: ["SampleSiteKit", "SampleShared", "Skerry", "SkerryTesting", "SkerryAssets", "SkerryActions"],
            exclude: ["__Snapshots__"]
        ),
    ]
)
