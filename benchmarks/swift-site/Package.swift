// swift-tools-version: 6.2
import PackageDescription

// The Skerry side of the phase 1 benchmark: a 5,000-post Markdown blog.
//
// SKERRY_PATH picks the Skerry checkout. The default is the real package; the
// benchmark runs set ../patched/skerry, because the real package crashes on more than
// ~4,090 pages (see ../RESULTS.md, "skerry gaps").
let skerryPath = Context.environment["SKERRY_PATH"] ?? "../.."

// BLOG_IMAGES=1 gives every post a hero Image from Sources/BlogSite/Assets/posts/<slug>.jpg
// (written by ../generate_images.sh) and links SkerryImages (libvips) to encode them.
// Without it the site is the phase 1 benchmark, so the two can be compared.
let images = Context.environment["BLOG_IMAGES"] == "1"

let package = Package(
    name: "swift-site",
    platforms: [.macOS(.v15)],
    dependencies: [
        // With images, through the checkout's Examples/skerry link: the path has to end in
        // "skerry" to stand in for the package skerry-images asks for.
        .package(name: "skerry", path: images ? skerryPath + "/Examples/skerry" : skerryPath),
    ] + (images ? [.package(url: "https://github.com/Skerry-swift/skerry-images.git", branch: "main")] : []) + [
        // Markdown: cmark-gfm, the C CommonMark + GFM reference implementation (phase 1
        // has no Markdown collection loader, so the benchmark brings its own).
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.8.0"),
    ],
    targets: [
        .target(
            name: "BlogShared",
            dependencies: [.product(name: "SkerryShared", package: "skerry")],
            exclude: ["routes.manifest"],
            plugins: [.plugin(name: "SkerryPlugin", package: "skerry")]
        ),
        .executableTarget(
            name: "BlogSite",
            dependencies: [
                "BlogShared",
                .product(name: "Skerry", package: "skerry"),
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
            ] + (images ? [
                .product(name: "SkerryAssets", package: "skerry"),
                .product(name: "SkerryImages", package: "skerry-images"),
            ] : []),
            exclude: images ? [] : ["Assets"],
            resources: [.copy("Public")] + (images ? [.copy("Assets")] : []),
            swiftSettings: images ? [.define("BLOG_IMAGES")] : [],
            plugins: [.plugin(name: "SkerryPlugin", package: "skerry")]
        ),
    ]
)
