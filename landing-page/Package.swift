// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "landing-page",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../swift-astro"),
    ],
    targets: [
        .executableTarget(
            name: "LandingPage",
            dependencies: [
                .product(name: "SwiftAstro", package: "swift-astro"),
            ],
            exclude: ["routes.manifest"],
            resources: [.copy("Public")],
            plugins: [
                .plugin(name: "SwiftAstroPlugin", package: "swift-astro"),
            ]
        ),
        .testTarget(
            name: "LandingPageTests",
            dependencies: [
                "LandingPage",
                .product(name: "SwiftAstroTesting", package: "swift-astro"),
            ]
        ),
    ]
)
