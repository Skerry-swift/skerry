// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "landing-page",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "skerry", path: "..", traits: ["Content"]),
    ],
    targets: [
        .executableTarget(
            name: "LandingPage",
            dependencies: [
                .product(name: "Skerry", package: "skerry"),
                .product(name: "SkerryContent", package: "skerry"),
            ],
            exclude: ["routes.manifest"],
            resources: [.copy("Public"), .copy("Content")],
            plugins: [
                .plugin(name: "SkerryPlugin", package: "skerry"),
            ]
        ),
        .testTarget(
            name: "LandingPageTests",
            dependencies: [
                "LandingPage",
                .product(name: "SkerryTesting", package: "skerry"),
            ]
        ),
    ]
)
