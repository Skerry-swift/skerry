import Foundation
@testable import SkerryScaffold
import Testing

/// A skerry checkout laid out as the guide's Getting started leaves it: the clone in
/// `skerry/`, the new project beside it.
func makeWorkspace() throws -> (workspace: URL, skerry: URL) {
    let workspace = FileManager.default.temporaryDirectory.appending(path: "skerry-new-\(UUID().uuidString)")
    let skerry = workspace.appending(path: "skerry")
    try FileManager.default.createDirectory(at: skerry, withIntermediateDirectories: true)
    try Data("// swift-tools-version: 6.4\n".utf8).write(to: skerry.appending(path: "Package.swift"))
    return (workspace, skerry)
}

@Suite("skerry new")
struct ScaffoldTests {
    @Test(arguments: ProjectTemplate.allCases)
    func everyTemplateHasTheWholeProject(template: ProjectTemplate) throws {
        let (workspace, skerry) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let generator = try ProjectGenerator(name: "my-site", template: template, skerry: .local(skerry), destination: workspace)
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
            // `${{ … }}` in the README is GitHub's, not a placeholder.
            #expect(text.firstMatch(of: #/\{\{\w/#) == nil && !path.contains("__Target__"), "\(template): \(path) has an unfilled placeholder")
        }
        // Every file the README's table names exists.
        for (name, _) in template.files {
            #expect(files.keys.contains { $0.hasPrefix("Sources/MySite/\(name)") }, "\(template): README names \(name)")
        }
        let manifest = try #require(files["Package.swift"])
        // Static-only: no template needs the server, and the blog and docs have Markdown.
        #expect(manifest.contains(template == .blog || template == .docs ? #".package(path: "../skerry", traits: ["Content"])"# : #".package(path: "../skerry")"#))
        #expect(!manifest.contains("SkerryServer") && manifest.contains("SkerryContent") == (template == .blog || template == .docs))
        #expect(manifest.contains(#".plugin(name: "SkerryPlugin", package: "skerry")"#))
        #expect(files["Sources/MySite/main.swift"]?.contains("SiteCommand.run(site)") == true)
        // Layout primitives, not hand-written layout CSS.
        let swift = files.filter { $0.key.hasSuffix(".swift") }.values.joined()
        #expect(swift.contains("Stack(") && swift.contains(".frame(maxWidth:"))
        #expect(files["Tests/MySiteTests/SiteTests.swift"]?.contains("import SkerryTesting") == true)
    }

    @Test func writesIntoANewFolderAndRefusesAFullOne() throws {
        let (workspace, skerry) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        let generator = try ProjectGenerator(name: "blog", template: .blog, skerry: .local(skerry), destination: workspace)
        let written = try generator.write(into: workspace)
        #expect(written.contains("Sources/Blog/Posts.swift"))
        #expect(FileManager.default.fileExists(atPath: workspace.appending(path: "blog/.gitignore").path))
        #expect(throws: ScaffoldError.self) { try generator.write(into: workspace) }
    }

    @Test func namesBecomeTargetsAndSiteNames() throws {
        #expect(ProjectGenerator.targetName(for: "my-site") == "MySite")
        #expect(ProjectGenerator.targetName(for: "notes_app2") == "NotesApp2")
        #expect(ProjectGenerator.targetName(for: "Blog") == "Blog")
        let (workspace, skerry) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace) }
        #expect(try ProjectGenerator(name: "my-app-site", template: .app, skerry: .local(skerry), destination: workspace).siteName == "My App Site")
        for bad in ["", "1site", "my site", "café", "../x", "skerry", "route", "site"] {
            #expect(throws: ScaffoldError.self, "\(bad)") {
                try ProjectGenerator(name: bad, template: .landing, skerry: .local(skerry), destination: workspace)
            }
        }
    }

    @Test(arguments: ProjectTemplate.allCases)
    func aSiteNameCanBeGiven(template: ProjectTemplate) throws {
        let destination = FileManager.default.temporaryDirectory
        let files = try ProjectGenerator(name: "my-site", template: template, siteName: "Acme: Notes", destination: destination).files()
        let text = files.map(\.contents).joined()
        #expect(text.contains(#""Acme: Notes""#))
        #expect(!text.contains("My Site"))
        for bad in ["", " ", #"a "b""#, #"a\b"#, "a\nb"] {
            #expect(throws: ScaffoldError.self, "\(bad)") {
                try ProjectGenerator(name: "my-site", template: template, siteName: bad, destination: destination)
            }
        }
    }

    @Test func aFailedBuildShowsTheErrorsWithoutTheCommands() {
        let error = "/s/Layout.swift:11:34: \u{1B}[1;31merror: \u{1B}[1;39mno member\u{1B}[0;0m"
        let output = """
            [3 / 9] MySite
            error: SwiftCompile normal arm64 failed with a nonzero exit code. Command line:     cd /s
            \(error)
             9 | Link(to: .home) {
               |     `- error: no member
            \(error)
            Failed frontend command:
            /usr/bin/swift-frontend -frontend -c /s/Layout.swift
            error: Build failed
            """
        #expect(BuildOutput.errors(in: output) == error)
        let linker = """
            Undefined symbols for architecture arm64:
            Failed frontend command:
            /usr/bin/swift-frontend -frontend
            error: link command failed
            """
        #expect(BuildOutput.errors(in: linker) == "Undefined symbols for architecture arm64:\nerror: link command failed")
    }

    /// Unless told to use a local copy, a site asks for Skerry by URL.
    @Test func sitesUseThePublishedSkerry() throws {
        let manifest = try #require(try ProjectGenerator(name: "my-site", template: .landing, destination: FileManager.default.temporaryDirectory)
            .files().first { $0.path == "Package.swift" }?.contents)
        #expect(manifest.contains("        \(SkerrySource.publishedDependency()),\n"))
        #expect(manifest.contains(#".product(name: "Skerry", package: "skerry")"#))
        #expect(!manifest.contains("path:"))
        #expect(SkerrySource.publishedDependency(release: nil) == #".package(url: "https://github.com/Skerry-swift/skerry.git", branch: "main")"#)
        // Patches only: before 1.0, a minor version may break a site.
        #expect(SkerrySource.publishedDependency(release: "0.1.0") == #".package(url: "https://github.com/Skerry-swift/skerry.git", .upToNextMinor(from: "0.1.0"))"#)
    }

    /// The tool and the sites it makes come from the same release.
    @Test func theInstallStepsCloneTheRelease() throws {
        let release = try #require(SkerrySource.latestRelease)
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["README.md", "docs/README.md", "landing-page/Sources/LandingPage/HomePage.swift", "landing-page/Sources/LandingPage/Content/docs/index.md"] {
            let text = try String(contentsOf: root.appending(path: file), encoding: .utf8)
            #expect(text.contains("git clone --branch \(release) "), "\(file)")
        }
        #expect(try String(contentsOf: root.appending(path: "CHANGELOG.md"), encoding: .utf8).contains("## \(release) ("))
        // The docs' manifests ask for the version the templates do.
        let docs = root.appending(path: "landing-page/Sources/LandingPage/Content/docs")
        for file in try FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("Skerry-swift/skerry.git\", ") {
                #expect(line.contains(".upToNextMinor(from: \"\(release)\")"), "\(file.lastPathComponent)")
            }
        }
    }

    @Test func theDependencyIsNamedAfterItsFolder() throws {
        let workspace = FileManager.default.temporaryDirectory.appending(path: "skerry-new-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: workspace) }
        let clone = workspace.appending(path: "Src")
        try FileManager.default.createDirectory(at: clone, withIntermediateDirectories: true)
        let manifest = try #require(try ProjectGenerator(name: "my-site", template: .landing, skerry: .local(clone), destination: workspace)
            .files().first { $0.path == "Package.swift" }?.contents)
        #expect(manifest.contains(#".package(path: "../Src")"#))
        #expect(manifest.contains(#".product(name: "Skerry", package: "src")"#))
        #expect(manifest.contains(#".plugin(name: "SkerryPlugin", package: "src")"#))
        #expect(!manifest.contains(#"package: "skerry""#))
    }

    @Test func dependencyPathsAreRelativeWhenNearby() {
        let root = URL(fileURLWithPath: "/Users/ada/Sites")
        #expect(ProjectGenerator.relativePath(from: root.appending(path: "my-site"), to: root.appending(path: "skerry")) == "../skerry")
        #expect(ProjectGenerator.relativePath(from: root.appending(path: "a/b/my-site"), to: root.appending(path: "skerry")) == "../../../skerry")
        // Far apart, the absolute path is clearer.
        #expect(ProjectGenerator.relativePath(from: URL(fileURLWithPath: "/tmp/x/y/z/my-site"), to: URL(fileURLWithPath: "/opt/skerry")) == "/opt/skerry")
    }

    /// Every Swift snippet in the guide's Getting started section is a generated file, so
    /// the template build test compiles it.
    @Test func readmeSnippetsAreGeneratedFiles() throws {
        let readme = try String(contentsOf: packageRoot.appending(path: "docs/README.md"), encoding: .utf8)
        let start = try #require(readme.range(of: "## Getting started"))
        let end = readme[start.upperBound...].range(of: "\n## ")?.lowerBound ?? readme.endIndex
        let section = String(readme[start.lowerBound..<end])
        let blocks = section.components(separatedBy: "```swift\n").dropFirst().map { $0.components(separatedBy: "```")[0] }
        #expect(blocks.count >= 2)

        let workspace = FileManager.default.temporaryDirectory
        let files = try ProjectGenerator(name: "my-site", template: .landing, destination: workspace).files()
        for block in blocks {
            #expect(files.contains { $0.contents.contains(block) }, "README snippet is not in the generated landing project:\n\(block)")
        }
        // The commands name the template's real target.
        #expect(section.contains("swift run --package-path skerry skerry new my-site"))
    }
}

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
