// swift-tools-version: 6.4
import PackageDescription
let package = Package(
    name: "A",
    dependencies: [.package(url: "https://github.com/swiftwasm/JavaScriptKit", exact: "0.60.0")],
    targets: [.executableTarget(name: "App", dependencies: [.product(name: "JavaScriptKit", package: "JavaScriptKit")])],
    swiftLanguageModes: [.v5]
)
