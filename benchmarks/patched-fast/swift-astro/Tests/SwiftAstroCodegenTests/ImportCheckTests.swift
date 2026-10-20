import Foundation
import SwiftAstroCodegenCore
import Testing

@Suite("Escape hatch import check (decision 5)")
struct ImportCheckTests {
    @Test(arguments: [
        ("import Elementary", true),
        ("public import Elementary", true),
        ("@preconcurrency import Elementary", true),
        ("@_exported public import Elementary", true),
        ("import struct Elementary.HTMLRaw", true),
        ("  import Elementary // why", true),
        ("import ElementaryUI", false),
        ("import SwiftAstro", false),
        ("// import Elementary", false),
        ("let importElementary = 1", false),
    ])
    func detectsImports(line: String, expected: Bool) {
        #expect(ImportCheck.importsElementary(line) == expected)
    }

    @Test func allowlistNeedsAReason() {
        let result = ImportCheck.check(
            sources: [("Raw.swift", "import Elementary\n"), ("Page.swift", "import SwiftAstro\n")],
            allowlist: "Raw.swift:\nOld.swift: gone", allowlistFile: "EscapeHatches.txt"
        )
        #expect(result.errors.contains { $0.contains("EscapeHatches.txt:1: error: an escape hatch needs a file and a reason") })
        #expect(result.errors.contains { $0.hasPrefix("Raw.swift:1: error: site code imports Elementary") })
        #expect(result.warnings == ["EscapeHatches.txt: warning: Old.swift is listed but does not import Elementary; remove the entry"])
    }

    @Test func allowlistedFilePasses() {
        let result = ImportCheck.check(
            sources: [("Feeds/RSS.swift", "import Foundation\nimport Elementary\n")],
            allowlist: "# file: reason\nFeeds/RSS.swift: Builds feed XML until Feed lands in phase 4\n",
            allowlistFile: "EscapeHatches.txt"
        )
        #expect(result == ImportCheck.Result())
    }

    // MARK: The build step itself

    func fixture(files: [String: String]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "swift-astro-site-\(UUID().uuidString)")
        for (path, text) in files {
            let url = dir.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return dir
    }

    func runTool(in dir: URL) throws -> BuildHarness.Output {
        let tool = try #require(BuildHarness.codegenTool, "SwiftAstroCodegen not found next to the tests")
        let sources = (FileManager.default.enumerator(atPath: dir.path)?.allObjects as? [String] ?? [])
            .filter { $0.hasSuffix(".swift") }.map { dir.appending(path: $0).path }
        return BuildHarness.run(tool.path, ["--target-dir", dir.path, "--output-dir", dir.appending(path: ".out").path, "--check-imports", "--"] + sources)
    }

    @Test func importingElementaryFailsTheBuildStep() throws {
        let dir = try fixture(files: [
            "Pages.swift": "import SwiftAstro\n",
            "Sneaky.swift": "import Foundation\nimport Elementary\nlet x = HTMLRaw(\"<b>\")\n",
        ])
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = try runTool(in: dir)
        #expect(output.status == 1)
        #expect(output.text.contains("Sneaky.swift:2: error: site code imports Elementary"), "\(output.text)")
        #expect(!output.text.contains("Pages.swift"))
    }

    @Test func allowlistedImportPassesTheBuildStep() throws {
        let dir = try fixture(files: [
            "Feeds/RSS.swift": "import Elementary\n",
            "EscapeHatches.txt": "Feeds/RSS.swift: Builds feed XML until Feed lands in phase 4\n",
        ])
        defer { try? FileManager.default.removeItem(at: dir) }
        let output = try runTool(in: dir)
        #expect(output.status == 0, "\(output.text)")
    }

    @Test func manifestErrorsFailTheBuildStep() throws {
        let dir = try fixture(files: ["routes.manifest": "home /\nhome /x\n"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let tool = try #require(BuildHarness.codegenTool)
        let output = BuildHarness.run(tool.path, ["--target-dir", dir.path, "--output-dir", dir.appending(path: ".out").path, "--routes", dir.appending(path: "routes.manifest").path, "--"])
        #expect(output.status == 1)
        #expect(output.text.contains("routes.manifest:2: error: case home is declared twice"), "\(output.text)")
    }
}
