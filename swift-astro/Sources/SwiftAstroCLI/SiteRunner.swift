import Foundation
import SwiftAstroHTTP
import SwiftAstroScaffold

/// `build` and `dev` for the package in the current folder. They run `swift package describe`
/// and `swift build` as a person would, so they need no command plugin: no sandbox, and no
/// build lock held between rebuilds. (A command plugin declared in swift-astro cost every
/// site 0.33-0.40 s per no-op build on macOS, though no build runs it.)
struct SiteRunner {
    let directory: URL
    let site: SitePackage.Site

    init(directory: URL, product: String?) throws {
        self.directory = directory
        let description = try Self.capture(["package", "describe", "--type", "json"], in: directory)
        site = try SitePackage(describeJSON: description).site(named: product)
    }

    /// Builds in release and writes the site to `dist/`, or to `--out`.
    func release(arguments: [String]) throws {
        print("swift-astro: building \(site.product) in release mode…")
        // Before the build's own output, which the child processes write directly.
        fflush(nil)
        let executable = try build(release: true)
        var arguments = arguments
        if !arguments.contains("--out") { arguments += ["--out", "dist"] }
        try run(executable, ["build"] + arguments)
    }

    /// Builds in debug and serves at http://127.0.0.1:4321/, building again when a file under
    /// `Sources/` or `Package.swift` changes. A static-only site is built into
    /// `.build/swift-astro-dev/` and served from there by this process, which reads files and
    /// both rule files on every request, so a new build shows on the next reload. A site with
    /// SwiftAstroServer renders on request through its own `dev`, restarted after each build.
    func dev(arguments: [String]) async throws {
        print("swift-astro: building \(site.product)… (the first build fetches and compiles swift-astro, which takes 10–30 s)")
        fflush(nil)
        if site.serves {
            try await devOnRequest(arguments: arguments)
            return
        }
        // --host and --port are the server's; the rest, such as --image-cache, go to `build`.
        var host = "127.0.0.1", port = 4321, buildArguments: [String] = []
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            if argument == "--host", let value = remaining.popFirst() {
                host = value
            } else if argument == "--port", let value = remaining.popFirst(), let number = Int(value) {
                port = number
            } else {
                buildArguments.append(argument)
            }
        }
        let output = directory.appending(path: ".build/swift-astro-dev")
        buildArguments += ["--out", output.path(percentEncoded: false)]
        let executable = try build(release: false)
        try run(executable, ["build"] + buildArguments, watched: true)
        let preview = try StaticSitePreview(directory: output)
        let server = try LocalHTTPServer(host: host, port: port)
        print("swift-astro: serving \(site.product) for development at \(preview.url(on: server)) (built again when you save; Control-C stops)")
        fflush(nil)
        server.start { preview.respond($0) }
        try await watch {
            do {
                try run(try build(release: false), ["build"] + buildArguments, watched: true)
            } catch {
                print("swift-astro: \(error), so the previous build is still being served. Fix the error and save.")
            }
        }
    }

    private func devOnRequest(arguments: [String]) async throws {
        var server = try launch(try build(release: false), ["dev"] + arguments, watched: true)
        try await watch {
            let executable: URL
            do {
                executable = try build(release: false)
            } catch {
                print("swift-astro: \(error), so the previous version keeps running. Fix the error and save.")
                return
            }
            server.terminate()
            server.waitUntilExit()
            do {
                server = try launch(executable, ["dev"] + arguments, watched: true)
            } catch {
                print("swift-astro: could not start \(site.product): \(error)")
            }
        } stopped: {
            server.isRunning ? nil : server.terminationStatus
        }
    }

    /// Polls `Sources/` and `Package.swift` every 0.7 s and calls `changed` after a change,
    /// until `stopped` returns the exit code of a server that stopped.
    private func watch(_ changed: () throws -> Void, stopped: () -> Int32? = { nil }) async throws {
        var stamp = snapshot()
        while true {
            try await Task.sleep(for: .milliseconds(700))
            if let code = stopped() { throw ScaffoldError("the server stopped (exit code \(code))") }
            let now = snapshot()
            guard now != stamp else { continue }
            stamp = now
            print("swift-astro: a file changed; rebuilding…")
            fflush(nil)
            try changed()
        }
    }

    /// Modification dates of every file under Sources/ and of Package.swift.
    private func snapshot() -> [String: Date] {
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

    /// Builds the site's product and returns its executable.
    private func build(release: Bool) throws -> URL {
        let configuration = release ? "release" : "debug"
        // Only errors are shown: a first-time reader should not have to judge dependency warnings.
        let output = try Self.combined(["build", "--product", site.product, "-c", configuration], in: directory)
        guard output.status == 0 else {
            let errors = output.text.split(separator: "\n").filter { $0.contains("error:") }
            print(errors.isEmpty ? output.text : errors.joined(separator: "\n"))
            throw ScaffoldError("the build failed")
        }
        let bin = try Self.capture(["build", "-c", configuration, "--show-bin-path"], in: directory)
        let path = String(decoding: bin, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(fileURLWithPath: path, isDirectory: true).appending(path: site.product)
    }

    /// `watched` tells the site that `dev` runs it: `build` uses the development stage unless
    /// `SWIFT_ASTRO_STAGE` says otherwise and skips the hint that debug builds render slowly.
    private func launch(_ executable: URL, _ arguments: [String], watched: Bool = false) throws -> Process {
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

    private func run(_ executable: URL, _ arguments: [String], watched: Bool = false) throws {
        let process = try launch(executable, arguments, watched: watched)
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            throw ScaffoldError("\(site.product) \(arguments.first ?? "") failed (exit code \(process.terminationStatus))")
        }
    }

    /// `swift <arguments>`, with its standard output returned and its errors shown as they come.
    private static func capture(_ arguments: [String], in directory: URL) throws -> Data {
        let process = swift(arguments, in: directory)
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ScaffoldError("`swift \(arguments.joined(separator: " "))` failed (exit code \(process.terminationStatus))")
        }
        return data
    }

    /// `swift <arguments>`, with its output and errors returned together.
    private static func combined(_ arguments: [String], in directory: URL) throws -> (status: Int32, text: String) {
        let process = swift(arguments, in: directory)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// The `swift` on PATH: the toolchain that `swift run swift-astro` was started with.
    private static func swift(_ arguments: [String], in directory: URL) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift"] + arguments
        process.currentDirectoryURL = directory
        return process
    }
}
