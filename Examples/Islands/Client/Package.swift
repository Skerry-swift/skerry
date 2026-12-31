// swift-tools-version: 6.4
import PackageDescription

// The islands' WebAssembly module. A package of its own, built with the Swift SDK for Wasm
// (build.sh), so that the site never resolves JavaScriptKit.
let package = Package(
    name: "islands-client",
    platforms: [.macOS(.v15)],
    dependencies: [
        // Pinned to what ElementaryUI accepts (DESIGN.md, Island modules).
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", exact: "0.59.0"),
    ],
    targets: [
        .executableTarget(name: "App", dependencies: [.product(name: "JavaScriptKit", package: "JavaScriptKit")]),
    ],
    swiftLanguageModes: [.v5]
)
