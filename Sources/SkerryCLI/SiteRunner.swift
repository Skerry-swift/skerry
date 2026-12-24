import Foundation
import SkerryHTTP
import SkerryScaffold
import SkerryShared

/// `build` and `dev` for the package in the current folder. They run `swift package describe`
/// and `swift build` as a person would, so they need no command plugin: no sandbox, and no
/// build lock held between rebuilds. (A command plugin declared in Skerry cost every
/// site 0.33-0.40 s per no-op build on macOS, though no build runs it.)
struct SiteRunner {
    let directory: URL
    let package: SitePackage
    let site: SitePackage.Site

    init(directory: URL, product: String?) throws {
        self.directory = directory
        let description = try Self.capture(["package", "describe", "--type", "json"], in: directory)
        package = try SitePackage(describeJSON: description)
        site = try package.site(named: product)
    }

    /// Builds in release and writes the site to `dist/`, or to `--out`.
    func release(arguments: [String]) throws {
        print("skerry: building \(site.product) in release mode…")
        // Before the build's own output, which the child processes write directly.
        fflush(nil)
        try compile(release: true)
        let executable = try executable(release: true)
        var arguments = arguments
        if !arguments.contains("--out") { arguments += ["--out", "dist"] }
        try run(executable, ["build"] + arguments)
    }

    /// Builds in debug and serves at http://127.0.0.1:4321/, following every save under
    /// `Sources/` or to `Package.swift`, and tells open browsers when to follow it. A
    /// static-only site is built into `.build/skerry-dev/` and served from there by this
    /// process, which reads files and both rule files on every request. A site with
    /// SkerryServer renders on request through its own `dev`, restarted after each change.
    ///
    /// Edits to files in `Public/`, and any change in `Content/`, skip the compiler: the site
    /// reads those from the source folder under `dev`, so running it again is enough.
    func dev(arguments: [String]) async throws {
        print("skerry: building \(site.product)… (the first build fetches and compiles Skerry, which takes 10–30 s)")
        fflush(nil)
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
        try compile(release: false)
        let executable = try executable(release: false)
        let reload = try ReloadServer(host: host, port: port == 0 ? 0 : port + 1)
        if site.serves {
            try await devOnRequest(executable, arguments: arguments, host: host, port: port, reload: reload)
        } else {
            try await devFromFolder(executable, arguments: buildArguments, host: host, port: port, reload: reload)
        }
    }

    private func devFromFolder(_ executable: URL, arguments: [String], host: String, port: Int, reload: ReloadServer) async throws {
        let output = directory.appending(path: ".build/skerry-dev")
        let arguments = ["build"] + arguments + ["--out", output.path(percentEncoded: false)]
        let environment = devEnvironment
        try run(executable, arguments, environment: environment)
        let preview = try StaticSitePreview(directory: output)
        let server = try LocalHTTPServer(host: host, port: port)
        print("skerry: serving \(site.product) for development at \(preview.url(on: server)) (the page follows when you save; Control-C stops)")
        fflush(nil)
        server.start { reload.respond($0, with: preview.respond) }
        try await watch(reload) { needsCompile in
            do {
                if needsCompile { try compile(release: false) }
                try run(executable, arguments, environment: environment)
                return true
            } catch {
                print("skerry: \(error), so the previous build is still being served. Fix the error and save.")
                return false
            }
        }
    }

    private func devOnRequest(_ executable: URL, arguments: [String], host: String, port: Int, reload: ReloadServer) async throws {
        let environment = devEnvironment.merging(reload.environment) { $1 }
        var server = try launch(executable, ["dev"] + arguments, environment: environment)
        try await watch(reload) { needsCompile in
            do {
                if needsCompile { try compile(release: false) }
            } catch {
                print("skerry: \(error), so the previous version keeps running. Fix the error and save.")
                return false
            }
            server.terminate()
            server.waitUntilExit()
            do {
                server = try launch(executable, ["dev"] + arguments, environment: environment)
            } catch {
                print("skerry: could not start \(site.product): \(error)")
                return false
            }
            // Pages load again only once the new server answers.
            for _ in 0..<500 where server.isRunning {
                if LocalHTTPServer.isListening(host: host, port: port) { return true }
                Thread.sleep(forTimeInterval: 0.02)
            }
            return false
        } stopped: {
            server.isRunning ? nil : server.terminationStatus
        }
    }

    /// Looks at `Sources/` and `Package.swift` every 0.25 s and calls `changed` after a
    /// change, saying whether to compile; it returns whether the new version is being served.
    /// Runs until `stopped` returns the exit code of a server that stopped.
    private func watch(_ reload: ReloadServer, _ changed: (_ needsCompile: Bool) -> Bool, stopped: () -> Int32? = { nil }) async throws {
        let folders = targetFolders.values
        var stamp = snapshot()
        // After a failure the next save has all of it to make up for, whatever it touches: the
        // compile, if that is what failed, and loading whole pages again.
        var failed = false, compileIsDue = false
        while true {
            try await Task.sleep(for: .milliseconds(250))
            if let code = stopped() { throw ScaffoldError("the server stopped (exit code \(code))") }
            var now = snapshot()
            guard now != stamp else { continue }
            // An editor may replace a file, or save several: wait until they are all there.
            while true {
                try await Task.sleep(for: .milliseconds(50))
                let settled = snapshot()
                if settled == now { break }
                now = settled
            }
            guard let change = DevChange(from: stamp, to: now, targetFolders: folders) else { continue }
            stamp = now
            let needsCompile = compileIsDue || change == .compile
            print(needsCompile ? "skerry: a file changed; rebuilding…" : "skerry: a file changed; no compile needed…")
            fflush(nil)
            let isServed = changed(needsCompile)
            if isServed { reload.send(stylesOnly: !failed && !needsCompile && change == .files(stylesOnly: true)) }
            failed = !isServed
            compileIsDue = needsCompile && !isServed
        }
    }

    /// Modification dates of every visible file under Sources/ and of Package.swift.
    private func snapshot() -> [String: Date] {
        var dates: [String: Date] = [:]
        // By path, so the keys start with `directory` even when it is reached through a symlink.
        let root = directory.path
        func note(_ path: String) {
            let full = root + "/" + path
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: full), attributes[.type] as? FileAttributeType != .typeDirectory else { return }
            dates[full] = attributes[.modificationDate] as? Date
        }
        note("Package.swift")
        guard let enumerator = FileManager.default.enumerator(atPath: root + "/Sources") else { return dates }
        for case let path as String in enumerator where !path.hasPrefix(".") && !path.contains("/.") {
            note("Sources/" + path)
        }
        return dates
    }

    /// The package's target folders, as full paths.
    private var targetFolders: [String: String] {
        package.targetFolders.mapValues { directory.path + "/" + $0 }
    }

    /// Tells the site that `dev` runs it: `build` uses the development stage unless
    /// `SKERRY_STAGE` says otherwise and skips the hint that debug builds render slowly, and
    /// `Public/` and `Content/` are read from their source folders.
    private var devEnvironment: [String: String] {
        let folders = (try? JSONEncoder().encode(targetFolders)).map { String(decoding: $0, as: UTF8.self) }
        return ["SKERRY_DEV_WATCHED": "1", DevReload.sourcesVariable: folders ?? "{}"]
    }

    /// Builds the site's product.
    private func compile(release: Bool) throws {
        let configuration = release ? "release" : "debug"
        // Only errors are shown: a first-time reader should not have to judge dependency warnings.
        let output = try Self.combined(["build", "--product", site.product, "-c", configuration], in: directory)
        guard output.status == 0 else {
            let errors = output.text.split(separator: "\n").filter { $0.contains("error:") }
            print(errors.isEmpty ? output.text : errors.joined(separator: "\n"))
            throw ScaffoldError("the build failed")
        }
    }

    /// Where ``compile(release:)`` puts the site's executable. Asking SwiftPM costs up to a
    /// second or so, and the answer stays the same between builds.
    private func executable(release: Bool) throws -> URL {
        let configuration = release ? "release" : "debug"
        let bin = try Self.capture(["build", "-c", configuration, "--show-bin-path"], in: directory)
        let path = String(decoding: bin, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(fileURLWithPath: path, isDirectory: true).appending(path: site.product)
    }

    private func launch(_ executable: URL, _ arguments: [String], environment: [String: String] = [:]) throws -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        try process.run()
        return process
    }

    private func run(_ executable: URL, _ arguments: [String], environment: [String: String] = [:]) throws {
        let process = try launch(executable, arguments, environment: environment)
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

    /// The `swift` on PATH: the toolchain that `swift run skerry` was started with.
    private static func swift(_ arguments: [String], in directory: URL) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift"] + arguments
        process.currentDirectoryURL = directory
        return process
    }
}
