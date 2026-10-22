import Foundation
import PackagePlugin

/// The swift-astro build plugin. For each target that uses it, one tool run:
///
/// - `routes.manifest` in the target → `Routes.swift`, the route enum with `location`,
///   `init?(location:)` and `rendering` generated from one declarative table;
/// - `Public/` in the target → `PublicAssets.swift`, typed `PublicAsset` symbols with
///   content hashes and SRI integrity (the target also declares `resources: [.copy("Public")]`);
/// - `Assets/` in the target → `Assets.swift`, `ImageAsset` symbols with dimensions and
///   `FontFile` symbols with metrics (the target declares `resources: [.copy("Assets")]`);
///   images are encoded later, by the site's build step;
/// - a route manifest naming `Route` in the target or a dependency, plus a dependency on
///   SwiftAstro → `SiteTypes.swift` with the `Link` and `PageMeta` typealiases;
/// - always: fails the build when a source file imports Elementary without an entry in
///   `EscapeHatches.txt`.
struct PluginFailure: Error, CustomStringConvertible {
    let description: String
}

@main
struct SwiftAstroPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let target = target as? SourceModuleTarget else { return [] }
        let fm = FileManager.default
        let dir = target.directoryURL
        let out = context.pluginWorkDirectoryURL
        var arguments = ["--target-dir", dir.path(percentEncoded: false), "--output-dir", out.path(percentEncoded: false), "--check-imports"]
        var inputs: [URL] = target.sourceFiles(withSuffix: "swift").map(\.url)
        var outputs: [URL] = [out.appending(path: "SwiftAstroBuildCheck.swift")]

        let allowlist = dir.appending(path: "EscapeHatches.txt")
        if fm.fileExists(atPath: allowlist.path(percentEncoded: false)) { inputs.append(allowlist) }

        let manifest = dir.appending(path: "routes.manifest")
        let hasManifest = fm.fileExists(atPath: manifest.path(percentEncoded: false))
        if hasManifest {
            arguments += ["--routes", manifest.path(percentEncoded: false)]
            inputs.append(manifest)
            outputs.append(out.appending(path: "Routes.swift"))
        }

        let publicDir = dir.appending(path: "Public", directoryHint: .isDirectory)
        if fm.fileExists(atPath: publicDir.path(percentEncoded: false)) {
            arguments += ["--public", publicDir.path(percentEncoded: false)]
            if let enumerator = fm.enumerator(at: publicDir, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator { inputs.append(url) }
            }
            outputs.append(out.appending(path: "PublicAssets.swift"))
        }

        // Assets/ gets a command of its own, so editing Swift code never re-reads the
        // images, and adding an image never re-runs the import check.
        var assetsCommand: Command?
        let assetsDir = dir.appending(path: "Assets", directoryHint: .isDirectory)
        if fm.fileExists(atPath: assetsDir.path(percentEncoded: false)) {
            guard target.recursiveTargetDependencies.contains(where: { $0.name == "SwiftAstroAssets" }) else {
                throw PluginFailure(description: "\(target.name) has an Assets/ folder but does not depend on SwiftAstroAssets; add .product(name: \"SwiftAstroAssets\", package: \"swift-astro\") to its dependencies")
            }
            assetsCommand = .buildCommand(
                displayName: "swift-astro assets for \(target.name)",
                executable: try context.tool(named: "SwiftAstroCodegen").url,
                arguments: ["--target-dir", dir.path(percentEncoded: false), "--output-dir", out.path(percentEncoded: false),
                            "--assets", assetsDir.path(percentEncoded: false)],
                // One input standing for every file: a site can have thousands of images, and
                // listing each one overflows the argument list SwiftPM builds for the sandbox.
                inputFiles: [try assetsStamp(for: assetsDir, in: out)],
                outputFiles: [out.appending(path: "Assets.swift")]
            )
        }

        // Typealiases: only for targets that can see SwiftAstro and a manifest-generated `Route`.
        let dependencies = target.recursiveTargetDependencies
        if dependencies.contains(where: { $0.name == "SwiftAstro" }) {
            var routeModule: String?
            var found = hasManifest && enumName(in: manifest) == "Route"
            if !found {
                for dependency in dependencies {
                    guard let module = dependency as? SourceModuleTarget else { continue }
                    let other = module.directoryURL.appending(path: "routes.manifest")
                    if fm.fileExists(atPath: other.path(percentEncoded: false)), enumName(in: other) == "Route" {
                        routeModule = module.moduleName
                        inputs.append(other)
                        found = true
                        break
                    }
                }
            }
            if found {
                arguments += ["--typealiases", routeModule ?? "-"]
                outputs.append(out.appending(path: "SiteTypes.swift"))
            }
        }

        arguments.append("--")
        arguments += target.sourceFiles(withSuffix: "swift").map { $0.url.path(percentEncoded: false) }
        return [
            .buildCommand(
                displayName: "swift-astro codegen and checks for \(target.name)",
                executable: try context.tool(named: "SwiftAstroCodegen").url,
                arguments: arguments,
                inputFiles: inputs,
                outputFiles: outputs
            )
        ] + (assetsCommand.map { [$0] } ?? [])
    }

    /// Writes one line per file in `Assets/` (path, size, modification time) to a file in
    /// the plugin's work directory, rewriting it only when a line changed, so the codegen
    /// command reruns exactly when an asset is added, removed or edited.
    private func assetsStamp(for assetsDir: URL, in workDirectory: URL) throws -> URL {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var lines: [String] = []
        let base = assetsDir.standardizedFileURL.path(percentEncoded: false)
        if let enumerator = fm.enumerator(at: assetsDir, includingPropertiesForKeys: keys) {
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                let path = String(url.standardizedFileURL.path(percentEncoded: false).dropFirst(base.count))
                lines.append("\(path)\t\(values.fileSize ?? 0)\t\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)")
            }
        }
        let text = lines.sorted().joined(separator: "\n") + "\n"
        let stamp = workDirectory.appending(path: "assets-inputs.txt")
        try fm.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        if (try? String(contentsOf: stamp, encoding: .utf8)) != text {
            try text.write(to: stamp, atomically: true, encoding: .utf8)
        }
        return stamp
    }

    private func enumName(in manifest: URL) -> String {
        guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { return "Route" }
        for line in text.components(separatedBy: .newlines) {
            let words = line.split(separator: " ").map(String.init)
            if words.first == "enum", words.count >= 2 { return words[1] }
        }
        return "Route"
    }
}
