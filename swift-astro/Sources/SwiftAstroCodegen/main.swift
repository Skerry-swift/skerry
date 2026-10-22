// The build plugin's tool. One invocation per target:
//
//   SwiftAstroCodegen --target-dir D --output-dir O --module M
//                     [--routes FILE] [--public DIR] [--assets DIR] [--typealiases ROUTE_MODULE|-]
//                     [--check-imports] -- source.swift ...
//
// Writes Routes.swift, PublicAssets.swift, Assets.swift and SiteTypes.swift into O as requested, and
// fails the build (exit 1) on manifest errors or a disallowed `import Elementary`.
import Foundation
import SwiftAstroCodegenCore

var arguments = Array(CommandLine.arguments.dropFirst())
var options: [String: String] = [:]
var flags: Set<String> = []
var sources: [String] = []
while !arguments.isEmpty {
    let arg = arguments.removeFirst()
    if arg == "--" { sources = arguments; break }
    if arg == "--check-imports" { flags.insert(arg); continue }
    guard !arguments.isEmpty else { break }
    options[arg] = arguments.removeFirst()
}

func fail(_ messages: [String]) -> Never {
    for message in messages { FileHandle.standardError.write(Data((message + "\n").utf8)) }
    exit(1)
}

guard let targetDir = options["--target-dir"], let outputDir = options["--output-dir"] else {
    fail(["usage: SwiftAstroCodegen --target-dir D --output-dir O [--routes F] [--public D] [--assets D] [--typealiases M|-] [--check-imports] -- sources"])
}
let output = URL(fileURLWithPath: outputDir, isDirectory: true)
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func write(_ source: String, _ name: String) throws {
    let url = output.appending(path: name)
    if (try? String(contentsOf: url, encoding: .utf8)) != source {
        try source.write(to: url, atomically: true, encoding: .utf8)
    }
}

do {
    if flags.contains("--check-imports") {
        // Written on every check, so the build system has an output to track for it.
        try write("// swift-astro build checks passed for this target.\n", "SwiftAstroBuildCheck.swift")
        let base = URL(fileURLWithPath: targetDir).standardizedFileURL.path + "/"
        let files = try sources.map { path -> (path: String, text: String) in
            let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
            let relative = standardized.hasPrefix(base) ? String(standardized.dropFirst(base.count)) : standardized
            return (relative, try String(contentsOfFile: path, encoding: .utf8))
        }
        let allowURL = URL(fileURLWithPath: targetDir).appending(path: ImportCheck.allowlistName)
        let allowlist = try? String(contentsOf: allowURL, encoding: .utf8)
        let result = ImportCheck.check(sources: files, allowlist: allowlist, allowlistFile: allowURL.path)
        for warning in result.warnings { print(warning) }
        if !result.errors.isEmpty {
            fail(result.errors.map { $0.hasPrefix("/") ? $0 : base + $0 })
        }
    }
    if let routes = options["--routes"] {
        let text = try String(contentsOfFile: routes, encoding: .utf8)
        let manifest = try RouteManifest.parse(text, file: routes)
        try write(manifest.swiftSource(sourceName: URL(fileURLWithPath: routes).lastPathComponent), "Routes.swift")
    }
    if let publicDir = options["--public"] {
        try write(try PublicAssetsGenerator.source(publicDir: URL(fileURLWithPath: publicDir, isDirectory: true)), "PublicAssets.swift")
    }
    if let assetsDir = options["--assets"] {
        try write(try AssetsGenerator.source(assetsDir: URL(fileURLWithPath: assetsDir, isDirectory: true)), "Assets.swift")
    }
    if let module = options["--typealiases"] {
        try write(TypealiasGenerator.source(routeModule: module == "-" ? nil : module), "SiteTypes.swift")
    }
} catch let error as RouteManifest.ParseError {
    fail(error.messages)
} catch let error as AssetsGenerator.Problem {
    fail(error.messages)
} catch {
    fail(["error: \(error)"])
}
