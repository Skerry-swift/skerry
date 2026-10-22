import Foundation
import SwiftAstroHTTP
import SwiftAstroScaffold
import Testing

/// Creates each template with the `swift-astro` tool, as the README tells a new user to,
/// then builds it, runs its tests and builds the site. Each project compiles swift-astro
/// from scratch (about 10–40 s on a laptop, longer on CI), so this runs only with
/// `SWIFT_ASTRO_TEMPLATE_BUILD=1`, and CI runs it as its own job.
@Suite(
    "Templates build",
    .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["SWIFT_ASTRO_TEMPLATE_BUILD"] == "1", "set SWIFT_ASTRO_TEMPLATE_BUILD=1")
)
struct TemplateBuildTests {
    struct Output {
        let status: Int32
        let text: String
    }

    static func run(_ executable: String, _ arguments: [String], in directory: URL) -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return Output(status: -1, text: "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }

    /// The `swift-astro` tool, built beside the tests.
    static var tool: String? {
        let candidates = Bundle.allBundles.map(\.bundleURL) + CommandLine.arguments.map { URL(fileURLWithPath: $0) }
        for url in candidates {
            var directory = url
            for _ in 0..<4 {
                directory = directory.deletingLastPathComponent()
                let tool = directory.appending(path: "swift-astro")
                var isDirectory: ObjCBool = false
                // Not the package folder, which is also named swift-astro.
                if FileManager.default.fileExists(atPath: tool.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                   FileManager.default.isExecutableFile(atPath: tool.path) { return tool.path }
            }
        }
        return nil
    }

    static var swift: String {
        #if os(macOS)
        let found = run("/usr/bin/xcrun", ["--find", "swift"], in: URL(fileURLWithPath: "/"))
        if found.status == 0 { return found.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        #endif
        return "/usr/bin/swift"
    }

    @Test(.timeLimit(.minutes(20)), arguments: ProjectTemplate.allCases)
    func templateBuildsTestsAndRenders(template: ProjectTemplate) throws {
        let tool = try #require(Self.tool, "the swift-astro tool was not built")
        let workspace = FileManager.default.temporaryDirectory.appending(path: "swift-astro-template-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let name = "\(template.rawValue)-site"
        let project = workspace.appending(path: name)
        let target = name.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        var timings: [String] = []
        func step(_ label: String, _ executable: String, _ arguments: [String], in directory: URL) throws {
            let started = Date()
            let output = Self.run(executable, arguments, in: directory)
            timings.append("\(label) \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
            try #require(output.status == 0, "\(template): \(label) failed:\n\(output.text.suffix(4000))")
        }

        try step("new", tool, ["new", name, "--template", template.rawValue, "--swift-astro", packageRoot.path], in: workspace)
        try step("build", Self.swift, ["build", "--build-tests"], in: project)
        try step("test", Self.swift, ["test", "--skip-build"], in: project)
        if template == .landing {
            // The README's path, through the command plugin: a release build into dist/.
            try step("astro build", Self.swift, ["package", "--disable-sandbox", "astro", "build"], in: project)
        } else {
            try step("site build", Self.swift, ["run", "--skip-build", target, "build", "--out", "dist"], in: project)
        }
        print("\(template): \(timings.joined(separator: ", "))")

        // What preview serves: the home page with the build's headers.
        let preview = try StaticSitePreview(directory: project.appending(path: "dist"))
        let home = preview.respond(HTTPRequest(method: "GET", path: "/"))
        #expect(home.status == 200)
        #expect(home.header("Content-Security-Policy")?.contains("script-src 'none'") == true)
        #expect(String(decoding: home.body, as: UTF8.self).contains("<h1"))
        #expect(preview.respond(HTTPRequest(method: "GET", path: "/missing/")).status == 404)
    }
}
