import Foundation
import Testing

/// Gap 6: a static-only site compiles without the server stack, which is in ../swift-astro-server.
@Suite("Package layout", .serialized)
struct PackageLayoutTests {
    static let serverStack = ["Hummingbird", "HummingbirdCore", "NIOCore", "NIOPosix", "NIOSSL", "NIOHTTP2", "Crypto", "X509", "HTTPTypes"]

    static var scratch: URL {
        (BuildHarness.scratchDirectory ?? FileManager.default.temporaryDirectory).appending(path: "layout-check")
    }

    /// The SwiftPM `swift` next to the compiler that built these tests.
    static func swiftTool() throws -> String {
        let control = "import SwiftAstro\n"
        let swiftc = try #require(BuildHarness.compiler(passing: control), "\(BuildHarness.diagnose(control))")
        return URL(fileURLWithPath: swiftc).deletingLastPathComponent().appending(path: "swift").path
    }

    @Test func manifestKeepsTheServerOutOfThePackage() throws {
        // Its own scratch path: the default .build is locked by the `swift test` running us.
        let output = BuildHarness.run(try Self.swiftTool(), ["package", "--package-path", BuildHarness.packageRoot.path, "--scratch-path", Self.scratch.path, "dump-package"])
        let json = try #require(try JSONSerialization.jsonObject(with: Data(output.text.utf8)) as? [String: Any], "\(output.text)")
        // The server is in ../swift-astro-server, so static-only sites never resolve its graph.
        let dependencies = "\(json["dependencies"] ?? "")"
        #expect(dependencies.contains("elementary"))
        #expect(!dependencies.contains("hummingbird"))
        #expect(!dependencies.contains("swift-http-types"))
        let targets = (json["targets"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        #expect(!targets.contains("SwiftAstroServer") && !targets.contains("SampleSite"))
        let products = (json["products"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        #expect(products.contains("SwiftAstro") && !products.contains("SwiftAstroServer"))
        // libvips is in ../swift-astro-images: a system library's pkg-config tree is evaluated
        // on every build of a graph that declares it, used or not.
        #expect(!products.contains("SwiftAstroImages"))
        #expect(!targets.contains { $0.contains("Vips") || $0 == "SwiftAstroImages" }, "\(targets)")
        // Image and Font are in SwiftAstroAssets, which the core does not depend on, so sites
        // without assets never compile them.
        #expect(products.contains("SwiftAstroAssets"))
        let core = (json["targets"] as? [[String: Any]])?.first { ($0["name"] as? String) == "SwiftAstro" }
        let coreDependencies = String(describing: core?["dependencies"] ?? "")
        #expect(core != nil && !coreDependencies.contains("SwiftAstroAssets"), "\(coreDependencies)")
        // The localhost server is the tool's: depending on it cost every site 1.7 s cold.
        #expect(!coreDependencies.contains("SwiftAstroHTTP"), "\(coreDependencies)")
    }

    /// Modules a static-only build must not produce.
    static let forbidden = Set(serverStack + ["SwiftAstroImages", "SwiftAstroHTTP"])

    /// Builds the SwiftAstro product's target and the static sample kit in their own scratch
    /// directory and checks that no server-stack module was compiled.
    @Test(.timeLimit(.minutes(10)))
    func staticOnlyTargetsBuildWithoutTheServerStack() throws {
        let scratch = Self.scratch
        // The scratch directory outlives a run (CI restores .build from its cache), so a module
        // an older package graph compiled would still be there. Remove the forbidden ones first:
        // the build recreates any that the current graph needs.
        if let enumerator = FileManager.default.enumerator(at: scratch, includingPropertiesForKeys: nil) {
            while let url = enumerator.nextObject() as? URL {
                if url.lastPathComponent == "checkouts" { enumerator.skipDescendants(); continue }
                if url.pathExtension == "swiftmodule", Self.forbidden.contains(url.deletingPathExtension().lastPathComponent) {
                    try FileManager.default.removeItem(at: url)
                    enumerator.skipDescendants()
                }
            }
        }
        let output = BuildHarness.run(try Self.swiftTool(), [
            "build", "--package-path", BuildHarness.packageRoot.path, "--scratch-path", scratch.path,
            "--target", "SampleSiteKit",
        ])
        #expect(output.status == 0, "\(output.text.suffix(2000))")
        var modules: [String] = []
        if let enumerator = FileManager.default.enumerator(at: scratch, includingPropertiesForKeys: nil) {
            while let url = enumerator.nextObject() as? URL {
                if url.pathExtension == "swiftmodule" { modules.append(url.deletingPathExtension().lastPathComponent) }
                if url.lastPathComponent == "checkouts" { enumerator.skipDescendants() }
            }
        }
        #expect(modules.contains("SwiftAstro") && modules.contains("Elementary"), "\(Set(modules).sorted())")
        let compiled = Set(modules).intersection(Self.serverStack)
        #expect(compiled.isEmpty, "server modules were compiled: \(compiled.sorted())")
        // The sample kit renders Image but leaves encoding to its executable, so libvips'
        // binding stays out of its build too, and the localhost server is the tool's.
        #expect(!modules.contains("SwiftAstroImages"), "SwiftAstroImages was compiled")
        #expect(!modules.contains("SwiftAstroHTTP"), "SwiftAstroHTTP was compiled")
    }
}
