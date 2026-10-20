// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SchemaSpikeD",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SchemaOrg", dependencies: []),
        .executableTarget(name: "App", dependencies: ["SchemaOrg"]),
    ],
    swiftLanguageModes: [.v5]
)
