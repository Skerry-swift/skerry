// swift-tools-version: 6.4
import PackageDescription

// A one-page site with one island. Build the module first, then the site:
//   Client/build.sh && swift run IslandsDemo build
let package = Package(
    name: "islands-demo",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../skerry"),
    ],
    targets: [
        .executableTarget(
            name: "IslandsDemo",
            dependencies: [
                .product(name: "Skerry", package: "skerry"),
                .product(name: "SkerryIslands", package: "skerry"),
            ],
            exclude: ["routes.manifest"],
            resources: [.copy("Public")],
            plugins: [.plugin(name: "SkerryPlugin", package: "skerry")]
        ),
    ]
)
