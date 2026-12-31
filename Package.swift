// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "skerry",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SkerryShared", targets: ["SkerryShared"]),
        .library(name: "Skerry", targets: ["Skerry"]),
        .library(name: "SkerryTesting", targets: ["SkerryTesting"]),
        // Image and Font, for sites with an Assets/ folder. Sites without assets don't import
        // it, so they don't compile it; encoding with libvips is in skerry-images.
        .library(name: "SkerryAssets", targets: ["SkerryAssets"]),
        // Form, Action and Session, for sites whose on-demand pages take form posts.
        .library(name: "SkerryActions", targets: ["SkerryActions"]),
        // Parts of a page that follow their data while it is open.
        .library(name: "SkerryLive", targets: ["SkerryLive"]),
        // Parts of a page run by WebAssembly.
        .library(name: "SkerryIslands", targets: ["SkerryIslands"]),
        .plugin(name: "SkerryPlugin", targets: ["SkerryPlugin"]),
        // `swift run skerry dev|build|preview` in a project, and
        // `swift run --package-path <this folder> skerry new my-site` outside one. A tool,
        // not a command plugin: declaring one cost every site 0.33-0.40 s per no-op build.
        .executable(name: "skerry", targets: ["SkerryCLI"]),
        // The Hummingbird server and databases. Each needs the trait of the same name:
        // `.package(url: …, traits: ["Server", "Database"])`.
        .library(name: "SkerryServer", targets: ["SkerryServer"]),
        .library(name: "SkerryDatabase", targets: ["SkerryDatabase"]),
        // Markdown collections with typed frontmatter. Needs the Content trait.
        .library(name: "SkerryContent", targets: ["SkerryContent"]),
        // The sample site's pages, for the executable in Examples/SampleSite
        // and the libvips tests in skerry-images.
        .library(name: "SampleSiteKit", targets: ["SampleSiteKit", "SampleShared"]),
    ],
    // All off by default, so a static site never resolves or compiles Hummingbird, the
    // database drivers, SwiftNIO or the Markdown and YAML parsers: every dependency below that
    // needs a trait is skipped while it is off. To build or test them here: `swift test --traits Server,Database,Content`.
    // The libvips encoder is in a repository of its own, skerry-images, because SwiftPM runs
    // pkg-config on every build of a graph that declares a system library, trait or not.
    traits: [
        .trait(name: "Server", description: "SkerryServer: pages rendered on demand, forms and the JSON API, on Hummingbird 2"),
        .trait(name: "Database", description: "SkerryDatabase: SQLite and Postgres"),
        .trait(name: "Content", description: "SkerryContent: collections of Markdown files with typed frontmatter"),
        .default(enabledTraits: []),
    ],
    dependencies: [
        .package(url: "https://github.com/elementary-swift/elementary.git", from: "0.8.2"),
        // Server
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.29.0"),
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.4.0"),
        .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", from: "2.0.0"),
        // Database
        .package(url: "https://github.com/vapor/sqlite-nio.git", from: "1.12.0"),
        .package(url: "https://github.com/vapor/postgres-nio.git", from: "1.29.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.30.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.80.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.6.0"),
        // Content. cmark rather than swift-markdown, which wraps it: 1 s to compile, not 6.
        .package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.8.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.3.1"),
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

        // `Live` and its event stream, plugged into the core as a SiteExtension.
        .target(name: "SkerryLive", dependencies: ["Skerry"]),

        // `Island` and its loader, plugged into the core as a SiteExtension. The module
        // itself is built from the site's own client package with the Swift SDK for Wasm.
        .target(
            name: "SkerryIslands",
            dependencies: ["Skerry", .product(name: "Elementary", package: "elementary")]
        ),

        // `serve(_:host:port:)` and `ServerCommand.run(site)`, which is `SiteCommand` with
        // `serve` wired to Hummingbird. Without its trait it holds only a message saying so.
        .target(
            name: "SkerryServer",
            dependencies: [
                "Skerry",
                .product(name: "Hummingbird", package: "hummingbird", condition: .when(traits: ["Server"])),
                .product(name: "HTTPTypes", package: "swift-http-types", condition: .when(traits: ["Server"])),
                .product(name: "ServiceLifecycle", package: "swift-service-lifecycle", condition: .when(traits: ["Server"])),
            ]
        ),

        // SQLite and Postgres behind `context.db`, with migrations and a fresh database per test.
        .target(
            name: "SkerryDatabase",
            dependencies: [
                "Skerry",
                .product(name: "SQLiteNIO", package: "sqlite-nio", condition: .when(traits: ["Database"])),
                .product(name: "PostgresNIO", package: "postgres-nio", condition: .when(traits: ["Database"])),
                .product(name: "NIOSSL", package: "swift-nio-ssl", condition: .when(traits: ["Database"])),
                .product(name: "Logging", package: "swift-log", condition: .when(traits: ["Database"])),
            ]
        ),

        // Collections of Markdown files with typed frontmatter, and Markdown as page content.
        .target(
            name: "SkerryContent",
            dependencies: [
                "Skerry",
                .product(name: "cmark-gfm", package: "swift-cmark", condition: .when(traits: ["Content"])),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark", condition: .when(traits: ["Content"])),
                .product(name: "Yams", package: "Yams", condition: .when(traits: ["Content"])),
            ]
        ),

        // A dependency-free HTTP/1.1 server on POSIX sockets for localhost only, behind the
        // tool's `preview` and `dev`: it serves a built folder with its _headers
        // and _redirects applied the way Cloudflare Pages and Netlify do. Skerry does not
        // depend on it, so sites never compile it (0.46 s of a cold compile on an M5 when it did).
        .target(name: "SkerryHTTP", dependencies: ["SkerryShared"]),

        // Project templates and the `skerry` tool (`new`, `dev`, `build`, `preview`). The
        // tool needs no Skerry or Elementary, so `swift run skerry` starts quickly.
        .target(name: "SkerryScaffold", resources: [.copy("Templates")]),
        .executableTarget(name: "SkerryCLI", dependencies: ["SkerryHTTP", "SkerryScaffold", "SkerryShared"]),

        // Build plugin: route tables, Public/ asset symbols, site typealiases, import check.
        .target(name: "SkerryCodegenCore", dependencies: ["SkerryShared"]),
        .executableTarget(name: "SkerryCodegen", dependencies: ["SkerryCodegenCore"]),
        .plugin(name: "SkerryPlugin", capability: .buildTool(), dependencies: ["SkerryCodegen"]),

        // Sample site. Its executable is a package of its own, Examples/SampleSite.
        .target(
            name: "SampleShared",
            dependencies: ["SkerryShared"],
            path: "Examples/SampleShared",
            exclude: ["routes.manifest"],
            plugins: ["SkerryPlugin"]
        ),
        .target(
            name: "SampleSiteKit",
            dependencies: ["SampleShared", "Skerry", "SkerryAssets", "SkerryActions", "SkerryLive"],
            path: "Examples/SampleSiteKit",
            resources: [.copy("Public"), .copy("Assets")],
            plugins: ["SkerryPlugin"]
        ),

        // The code the documentation shows, so that it always compiles. A test compares it with
        // the pages in landing-page. Empty without all the traits.
        .target(
            name: "GuideSite",
            dependencies: ["Skerry", "SkerryAssets", "SkerryActions", "SkerryLive", "SkerryServer", "SkerryDatabase", "SkerryContent"],
            path: "Examples/GuideSite",
            exclude: ["routes.manifest"],
            resources: [.copy("Public"), .copy("Content"), .copy("Assets")],
            plugins: ["SkerryPlugin"]
        ),

        .testTarget(name: "SkerryTests", dependencies: ["Skerry", "SkerryShared", "SkerryTesting", "SkerryAssets", "SkerryActions", "SkerryLive", "SkerryHTTP", "SkerryIslands"]),
        .testTarget(
            name: "SkerryToolingTests",
            // The tool is built first so the template tests can run it as a user would.
            dependencies: ["SkerryHTTP", "SkerryScaffold", "SkerryCLI", "SkerryShared"]
        ),
        .testTarget(
            name: "SkerryCodegenTests",
            // Skerry and the codegen tool are built first so the compile-check and
            // import-check tests can run against them, the server and database for their
            // message about a missing trait.
            dependencies: ["SkerryCodegenCore", "SkerryShared", "Skerry", "SkerryCodegen", "SkerryServer", "SkerryDatabase", "SkerryContent"]
        ),
        .testTarget(
            name: "SampleSiteTests",
            dependencies: ["SampleSiteKit", "SampleShared", "Skerry", "SkerryTesting", "SkerryAssets", "SkerryActions"],
            exclude: ["__Snapshots__"]
        ),
        // The sample site over real sockets, through Hummingbird. Empty without the trait.
        .testTarget(
            name: "SkerryServerTests",
            dependencies: [
                "SkerryServer", "SampleSiteKit", "SkerryActions", "SkerryLive", "SkerryAssets",
                .product(name: "Hummingbird", package: "hummingbird", condition: .when(traits: ["Server"])),
                .product(name: "HummingbirdTesting", package: "hummingbird", condition: .when(traits: ["Server"])),
            ]
        ),
        .testTarget(name: "GuideSiteTests", dependencies: ["GuideSite", "Skerry", "SkerryTesting", "SkerryDatabase"]),
        // Empty without the trait.
        .testTarget(name: "SkerryContentTests", dependencies: ["SkerryContent", "Skerry", "SkerryTesting"]),
        // Empty without the trait.
        .testTarget(
            name: "SkerryDatabaseTests",
            dependencies: [
                "SkerryDatabase", "Skerry", "SkerryActions",
                .product(name: "NIOCore", package: "swift-nio", condition: .when(traits: ["Database"])),
            ]
        ),
    ]
)
