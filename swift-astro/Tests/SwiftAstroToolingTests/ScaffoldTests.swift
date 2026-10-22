import Foundation
@testable import SwiftAstroScaffold
import Testing

/// A swift-astro checkout laid out as the README's Getting started leaves it: the clone in
/// `swift-astro/`, the new project beside it.
func makeWorkspace() throws -> (workspace: URL, swiftAstro: URL) {
    let workspace = FileManager.default.temporaryDirectory.appending(path: "swift-astro-new-\(UUID().uuidString)")
    let swiftAstro = workspace.appending(path: "swift-astro/swift-astro")
    try FileManager.default.createDirectory(at: swiftAstro, withIntermediateDirectories: true)
    try Data("// swift-tools-version: 6.2\n".utf8).write(to: swiftAstro.appending(path: "Package.swift"))
    return (workspace, swiftAstro)
}

@Suite("swift-astro new")
struct ScaffoldTests {
    @Test(arguments: ProjectTemplate.allCases)
    func everyTemplateHasTheWholeProject(template: ProjectTemplate) throws {
        let (workspace, swiftAstro) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let generator = try ProjectGenerator(name: "my-site", template: template, swiftAstroPath: swiftAstro, destination: workspace)
        let files = Dictionary(uniqueKeysWithValues: try generator.files().map { ($0.path, $0.contents) })
        for path in [
            "Package.swift", ".gitignore", "README.md",
            "Sources/MySite/main.swift", "Sources/MySite/Site.swift", "Sources/MySite/Layout.swift",
            "Sources/MySite/routes.manifest", "Sources/MySite/Public/styles.css", "Sources/MySite/Public/favicon.svg",
            "Tests/MySiteTests/SiteTests.swift",
        ] {
            #expect(files[path] != nil, "\(template) is missing \(path)")
        }
        for (path, text) in files {
            #expect(!text.contains("{{") && !path.contains("__Target__"), "\(template): \(path) has an unfilled placeholder")
        }
        // Every file the README's table names exists.
        for (name, _) in template.files {
            #expect(files["Sources/MySite/\(name)"] != nil, "\(template): README names \(name)")
        }
        let manifest = try #require(files["Package.swift"])
        #expect(manifest.contains(#".package(path: "../swift-astro/swift-astro")"#))
        // Static-only: no template needs the server package.
        #expect(!manifest.contains("swift-astro-server") && !manifest.contains("SwiftAstroServer"))
        #expect(manifest.contains(#".plugin(name: "SwiftAstroPlugin", package: "swift-astro")"#))
        #expect(files["Sources/MySite/main.swift"]?.contains("SiteCommand.run(site)") == true)
        // Layout primitives, not hand-written layout CSS.
        let swift = files.filter { $0.key.hasSuffix(".swift") }.values.joined()
        #expect(swift.contains("Stack(") && swift.contains(".frame(maxWidth:"))
        #expect(files["Tests/MySiteTests/SiteTests.swift"]?.contains("import SwiftAstroTesting") == true)
    }

    @Test func writesIntoANewFolderAndRefusesAFullOne() throws {
        let (workspace, swiftAstro) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let generator = try ProjectGenerator(name: "blog", template: .blog, swiftAstroPath: swiftAstro, destination: workspace)
        let written = try generator.write(into: workspace)
        #expect(written.contains("Sources/Blog/Posts.swift"))
        #expect(FileManager.default.fileExists(atPath: workspace.appending(path: "blog/.gitignore").path))
        #expect(throws: ScaffoldError.self) { try generator.write(into: workspace) }
    }

    @Test func namesBecomeTargetsAndSiteNames() throws {
        #expect(ProjectGenerator.targetName(for: "my-site") == "MySite")
        #expect(ProjectGenerator.targetName(for: "notes_app2") == "NotesApp2")
        #expect(ProjectGenerator.targetName(for: "Blog") == "Blog")
        let (workspace, swiftAstro) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        #expect(try ProjectGenerator(name: "my-app-site", template: .app, swiftAstroPath: swiftAstro, destination: workspace).siteName == "My App Site")
        for bad in ["", "1site", "my site", "café", "../x", "swift-astro", "route", "site"] {
            #expect(throws: ScaffoldError.self, "\(bad)") {
                try ProjectGenerator(name: bad, template: .landing, swiftAstroPath: swiftAstro, destination: workspace)
            }
        }
    }

    @Test func theDependencyIsNamedAfterItsFolder() throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "swift-astro-new-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workspace) }
        let clone = workspace.appending(path: "Src")
        try FileManager.default.createDirectory(at: clone, withIntermediateDirectories: true)
        let manifest = try #require(try ProjectGenerator(name: "my-site", template: .landing, swiftAstroPath: clone, destination: workspace)
            .files().first { $0.path == "Package.swift" }?.contents)
        #expect(manifest.contains(#".package(path: "../Src")"#))
        #expect(manifest.contains(#".product(name: "SwiftAstro", package: "src")"#))
        #expect(manifest.contains(#".plugin(name: "SwiftAstroPlugin", package: "src")"#))
        #expect(!manifest.contains(#"package: "swift-astro""#))
    }

    @Test func dependencyPathsAreRelativeWhenNearby() {
        let root = URL(fileURLWithPath: "/Users/ada/Sites")
        #expect(ProjectGenerator.relativePath(from: root.appending(path: "my-site"), to: root.appending(path: "swift-astro/swift-astro")) == "../swift-astro/swift-astro")
        #expect(ProjectGenerator.relativePath(from: root.appending(path: "a/b/my-site"), to: root.appending(path: "swift-astro")) == "../../../swift-astro")
        // Far apart, the absolute path is clearer.
        #expect(ProjectGenerator.relativePath(from: URL(fileURLWithPath: "/tmp/x/y/z/my-site"), to: URL(fileURLWithPath: "/opt/swift-astro")) == "/opt/swift-astro")
    }

    /// Every Swift snippet in the README's Getting started section is a generated file, so
    /// the template build test compiles it.
    @Test func readmeSnippetsAreGeneratedFiles() throws {
        let readme = try String(contentsOf: packageRoot.appending(path: "README.md"), encoding: .utf8)
        let start = try #require(readme.range(of: "## Getting started"))
        let end = readme[start.upperBound...].range(of: "\n## ")?.lowerBound ?? readme.endIndex
        let section = String(readme[start.lowerBound..<end])
        let blocks = section.components(separatedBy: "```swift\n").dropFirst().map { $0.components(separatedBy: "```")[0] }
        #expect(blocks.count >= 2)

        let (workspace, swiftAstro) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let files = try ProjectGenerator(name: "my-site", template: .landing, swiftAstroPath: swiftAstro, destination: workspace).files()
        for block in blocks {
            #expect(files.contains { $0.contents.contains(block) }, "README snippet is not in the generated landing project:\n\(block)")
        }
        // The commands name the template's real target.
        #expect(section.contains("swift run --package-path swift-astro/swift-astro swift-astro new my-site"))
    }
}

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
