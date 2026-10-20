// swift-tools-version: 6.0
import PackageDescription

// Baseline: the app alone, no schema module. Measures SwiftPM + driver overhead.
let package = Package(
    name: "SchemaSpikeZ",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "App"),
    ],
    swiftLanguageModes: [.v5]
)
