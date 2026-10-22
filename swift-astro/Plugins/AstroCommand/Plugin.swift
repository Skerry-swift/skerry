import Foundation
import PackagePlugin

/// `swift package astro <command>`, for packages that depend on swift-astro:
///
/// - `dev`: builds the site in debug, serves it at http://127.0.0.1:4321/, and rebuilds and
///   restarts when a file under `Sources/` or `Package.swift` changes.
/// - `build`: builds in release and writes the site to `dist/`.
/// - `preview`: serves `dist/` with its `_headers` and `_redirects` applied.
/// - `new <name>`: creates a project in the current folder (see the `swift-astro` tool).
///
/// macOS runs package plugins in a sandbox that forbids listening on a port, even with
/// `--allow-network-connections local`, and writing `dist/`, so these commands need
/// `swift package --disable-sandbox astro …`. Linux has no plugin sandbox.
@main
struct AstroCommand: CommandPlugin {
    func performCommand(context: PluginContext, arguments: [String]) async throws {
        var arguments = arguments
        let command = arguments.isEmpty ? "help" : arguments.removeFirst()
        let tool = try context.tool(named: "SwiftAstroCLI").url
        let packageDirectory = context.package.directoryURL

        switch command {
        case "new":
            // The user's own folder, not the package's: the plugin runs where they typed.
            if !arguments.contains("--swift-astro"), let swiftAstro = swiftAstroDirectory(context) {
                arguments += ["--swift-astro", swiftAstro.path(percentEncoded: false)]
            }
            try run(tool, ["new"] + arguments, in: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        case "preview", "templates":
            try run(tool, [command] + arguments, in: packageDirectory)
        case "build":
            try requireWritable(packageDirectory)
            let product = try siteProduct(context, &arguments)
            print("swift-astro: building \(product) in release mode…")
            let site = try build(product, .release)
            if !arguments.contains("--out") { arguments += ["--out", "dist"] }
            try run(site, ["build"] + arguments, in: packageDirectory)
        case "dev":
            try requireWritable(packageDirectory)
            let product = try siteProduct(context, &arguments)
            try await dev(product, arguments: arguments, in: packageDirectory)
        default:
            print("""
                usage: swift package --disable-sandbox astro dev [--port 4321] [--product <name>]
                       swift package --disable-sandbox astro build [--out dist] [--product <name>]
                       swift package --disable-sandbox astro preview [--dist dist] [--port 4321]
                       swift package --disable-sandbox astro new <name> [--template landing|blog|docs|app]
                """)
            if command != "help" { throw AstroError("unknown command \(command)") }
        }
    }

    struct AstroError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    /// The executable that uses SwiftAstro, or the one named by `--product`.
    private func siteProduct(_ context: PluginContext, _ arguments: inout [String]) throws -> String {
        if let index = arguments.firstIndex(of: "--product"), index + 1 < arguments.count {
            let name = arguments[index + 1]
            arguments.removeSubrange(index...index + 1)
            return name
        }
        let sites = context.package.products(ofType: ExecutableProduct.self).filter { product in
            product.mainTarget.recursiveTargetDependencies.contains { $0.name == "SwiftAstro" }
        }
        switch sites.count {
        case 1: return sites[0].name
        case 0: throw AstroError("this package has no executable that depends on SwiftAstro; create one with `swift-astro new`")
        default: throw AstroError("several executables use SwiftAstro (\(sites.map(\.name).joined(separator: ", "))); pick one with --product")
        }
    }

    private func build(_ product: String, _ configuration: PackageManager.BuildConfiguration) throws -> URL {
        // Only errors are shown: a first-time reader should not have to judge dependency warnings.
        let result = try packageManager.build(.product(product), parameters: .init(configuration: configuration, logging: .concise))
        guard result.succeeded, let executable = result.builtArtifacts.first(where: { $0.kind == .executable }) else {
            let errors = result.logText.components(separatedBy: .newlines).filter { $0.contains("error:") }
            print(errors.isEmpty ? result.logText : errors.joined(separator: "\n"))
            throw AstroError("the build failed")
        }
        return executable.url
    }

    private func dev(_ product: String, arguments: [String], in directory: URL) async throws {
        print("swift-astro: building \(product)… (the first build fetches and compiles swift-astro, which takes a minute or two)")
        var executable = try build(product, .debug)
        var server = try launch(executable, ["dev"] + arguments, in: directory, watched: true)
        var stamp = snapshot(directory)
        while true {
            try await Task.sleep(for: .milliseconds(700))
            if !server.isRunning {
                throw AstroError("the server stopped (exit code \(server.terminationStatus))")
            }
            let now = snapshot(directory)
            guard now != stamp else { continue }
            stamp = now
            print("swift-astro: a file changed; rebuilding…")
            do {
                executable = try build(product, .debug)
            } catch {
                print("swift-astro: the build failed, so the previous version keeps running. Fix the error and save.")
                continue
            }
            server.terminate()
            server.waitUntilExit()
            server = try launch(executable, ["dev"] + arguments, in: directory, watched: true)
        }
    }

    /// Modification dates of every file under Sources/ and of Package.swift.
    private func snapshot(_ directory: URL) -> [String: Date] {
        var dates: [String: Date] = [:]
        let manifest = directory.appending(path: "Package.swift")
        dates[manifest.path] = (try? manifest.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let sources = directory.appending(path: "Sources")
        guard let enumerator = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: [.contentModificationDateKey]) else { return dates }
        for case let url as URL in enumerator {
            dates[url.path] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        }
        return dates
    }

    /// `watched` tells the site's `dev` that this plugin rebuilds it, so it skips that hint.
    private func launch(_ executable: URL, _ arguments: [String], in directory: URL, watched: Bool = false) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        if watched {
            process.environment = ProcessInfo.processInfo.environment.merging(["SWIFT_ASTRO_DEV_WATCHED": "1"]) { $1 }
        }
        try process.run()
        return process
    }

    private func run(_ executable: URL, _ arguments: [String], in directory: URL) throws {
        let process = try launch(executable, arguments, in: directory)
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw AstroError("astro \(arguments.first ?? "") failed (exit code \(process.terminationStatus))")
        }
    }

    /// Fails early with the fix when the macOS plugin sandbox would block writing dist/.
    private func requireWritable(_ directory: URL) throws {
        let probe = directory.appending(path: ".swift-astro-sandbox-check")
        guard FileManager.default.createFile(atPath: probe.path, contents: Data()) else {
            throw AstroError("SwiftPM's plugin sandbox blocks writing files and serving pages. Run it as `swift package --disable-sandbox astro …`.")
        }
        try? FileManager.default.removeItem(at: probe)
    }

    /// The swift-astro package folder: the root package itself, or the dependency.
    private func swiftAstroDirectory(_ context: PluginContext) -> URL? {
        if context.package.displayName == "swift-astro" { return context.package.directoryURL }
        var queue = context.package.dependencies.map(\.package)
        while !queue.isEmpty {
            let package = queue.removeFirst()
            if package.displayName == "swift-astro" || package.id == "swift-astro" { return package.directoryURL }
            queue += package.dependencies.map(\.package)
        }
        return nil
    }
}
