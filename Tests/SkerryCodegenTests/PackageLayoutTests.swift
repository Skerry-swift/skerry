import Foundation
import Testing

/// Gap 6: a static-only site compiles without the server stack, which needs the Server trait.
@Suite("Package layout", .serialized)
struct PackageLayoutTests {
    static let serverStack = ["Hummingbird", "HummingbirdCore", "NIOCore", "NIOPosix", "NIOSSL", "NIOHTTP2", "Crypto", "X509", "HTTPTypes", "Yams", "cmark_gfm"]

    static var scratch: URL {
        (BuildHarness.scratchDirectory ?? FileManager.default.temporaryDirectory).appending(path: "layout-check")
    }

    /// The SwiftPM `swift` next to the compiler that built these tests.
    static func swiftTool() throws -> String {
        let control = "import Skerry\n"
        let swiftc = try #require(BuildHarness.compiler(passing: control), "\(BuildHarness.diagnose(control))")
        return URL(fileURLWithPath: swiftc).deletingLastPathComponent().appending(path: "swift").path
    }

    /// With its traits off, the package resolves Elementary alone, so a static site never
    /// fetches Hummingbird, the database drivers or SwiftNIO.
    @Test func onlyElementaryIsResolvedWithoutTraits() throws {
        // Its own scratch path: the default .build is locked by the `swift test` running us.
        let output = BuildHarness.run(try Self.swiftTool(), ["package", "--package-path", BuildHarness.packageRoot.path, "--scratch-path", Self.scratch.path, "show-dependencies", "--format", "flatlist"])
        let resolved = output.text.split(separator: "\n").map(String.init).filter { !$0.contains(" ") }
        #expect(output.status == 0 && resolved == ["elementary"], "\(output.text)")
    }

    #if !Server && !Database && !Content
    /// Forgetting the trait is an error that says which one to turn on.
    @Test(arguments: [("SkerryServer", "ServerCommand.self", "Server"), ("SkerryDatabase", "Database.self", "Database"), ("SkerryContent", "Collection<Int>(loader: .files(\"posts/*.md\", in: .main))", "Content"), ("SkerryContent", "Markdown.self", "Content")])
    func aMissingTraitIsNamed(module: String, use: String, trait: String) throws {
        let control = "import Foundation\nimport \(module)\n"
        let swiftc = try #require(BuildHarness.compiler(passing: control), "\(BuildHarness.diagnose(control))")
        let output = BuildHarness.typecheck(control + "let used = \(use)\n", with: swiftc)
        #expect(output.status != 0 && output.text.contains("Turn on Skerry's \(trait) trait"), "\(output.text)")
    }
    #endif

    @Test func manifestKeepsLibvipsOutOfThePackage() throws {
        let output = BuildHarness.run(try Self.swiftTool(), ["package", "--package-path", BuildHarness.packageRoot.path, "--scratch-path", Self.scratch.path, "dump-package"])
        let json = try #require(try JSONSerialization.jsonObject(with: Data(output.text.utf8)) as? [String: Any], "\(output.text)")
        let targets = (json["targets"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        let products = (json["products"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        // libvips is in skerry-images: a system library's pkg-config tree is evaluated
        // on every build of a graph that declares it, used or not, trait or not.
        #expect(!products.contains("SkerryImages"))
        #expect(!targets.contains { $0.contains("Vips") || $0 == "SkerryImages" }, "\(targets)")
        // Image and Font are in SkerryAssets, which the core does not depend on, so sites
        // without assets never compile them.
        #expect(products.contains("SkerryAssets"))
        let core = (json["targets"] as? [[String: Any]])?.first { ($0["name"] as? String) == "Skerry" }
        let coreDependencies = String(describing: core?["dependencies"] ?? "")
        #expect(core != nil && !coreDependencies.contains("SkerryAssets"), "\(coreDependencies)")
        // The localhost server is the tool's: depending on it cost every site 1.7 s cold.
        #expect(!coreDependencies.contains("SkerryHTTP"), "\(coreDependencies)")
    }

    /// Modules a static-only build must not produce.
    static let forbidden = Set(serverStack + ["SkerryImages", "SkerryHTTP"])

    /// Builds the Skerry product's target and the static sample kit in their own scratch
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
        #expect(modules.contains("Skerry") && modules.contains("Elementary"), "\(Set(modules).sorted())")
        let compiled = Set(modules).intersection(Self.serverStack)
        #expect(compiled.isEmpty, "server modules were compiled: \(compiled.sorted())")
        // The sample kit renders Image but leaves encoding to its executable, so libvips'
        // binding stays out of its build too, and the localhost server is the tool's.
        #expect(!modules.contains("SkerryImages"), "SkerryImages was compiled")
        #expect(!modules.contains("SkerryHTTP"), "SkerryHTTP was compiled")
    }
}
