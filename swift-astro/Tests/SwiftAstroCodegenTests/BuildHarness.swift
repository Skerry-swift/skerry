import Foundation

/// Runs the real compiler and the real codegen tool from inside a test, against the build
/// products of the toolchain running the tests. Used for checks that must fail to compile
/// or fail the build, which no in-process assertion can express.
enum BuildHarness {
    struct Output {
        let status: Int32
        let text: String
    }

    /// The directory holding the test bundle, `SwiftAstro.swiftmodule` and the tools.
    static let productsDirectory: URL? = {
        let candidates = Bundle.allBundles.map(\.bundleURL) + CommandLine.arguments.map { URL(fileURLWithPath: $0) }
        for url in candidates {
            var dir = url
            for _ in 0..<4 {
                dir = dir.deletingLastPathComponent()
                if FileManager.default.fileExists(atPath: dir.appending(path: "SwiftAstro.swiftmodule").path)
                    || FileManager.default.fileExists(atPath: dir.appending(path: "Modules/SwiftAstro.swiftmodule").path) {
                    return dir
                }
            }
        }
        return nil
    }()

    static var moduleDirectory: URL? {
        guard let products = productsDirectory else { return nil }
        let modules = products.appending(path: "Modules")
        return FileManager.default.fileExists(atPath: modules.appending(path: "SwiftAstro.swiftmodule").path) ? modules : products
    }

    /// The scratch directory the products live in: the nearest ancestor holding the
    /// `checkouts` folder (`.build` by default, or any `--scratch-path`).
    static var scratchDirectory: URL? {
        var dir = productsDirectory
        while let current = dir, current.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: current.appending(path: "checkouts").path) { return current }
            dir = current.deletingLastPathComponent()
        }
        return nil
    }

    static var packageRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every module map C dependencies need when another process loads the Swift modules.
    /// One map per module name, since build directories hold several copies.
    static let moduleMaps: [String] = {
        var maps: [String: String] = [:]
        for root in [packageRoot.appending(path: "Sources"), scratchDirectory].compactMap({ $0 }) {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "modulemap" && !url.path.contains("/Benchmarks/") {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                let names = text.components(separatedBy: .newlines).compactMap { line -> String? in
                    let words = line.split(separator: " ").map(String.init)
                    guard let index = words.firstIndex(of: "module"), index + 1 < words.count, !line.hasPrefix(" ") else { return nil }
                    return words[index + 1]
                }
                guard let name = names.first, maps[name] == nil else { continue }
                maps[name] = url.path
            }
        }
        return maps.values.sorted()
    }()

    static func run(_ executable: String, _ arguments: [String]) -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return Output(status: -1, text: "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
    }

    static func writeTemp(_ source: String, name: String = "Snippet.swift") -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "swift-astro-harness-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name)
        try? source.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Candidate compilers; the right one is the one whose positive control type-checks,
    /// since modules only load in the compiler that built them.
    static let compilers: [String] = {
        var list: [String] = []
        if let exec = ProcessInfo.processInfo.environment["SWIFT_EXEC"] { list.append(exec) }
        let toolchains = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Developer/Toolchains")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: toolchains.path)) ?? [] {
            list.append(toolchains.appending(path: "\(name)/usr/bin/swiftc").path)
        }
        let xcrun = run("/usr/bin/xcrun", ["--find", "swiftc"])
        if xcrun.status == 0 { list.append(xcrun.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        list += ["/usr/bin/swiftc", "/usr/local/bin/swiftc"]
        return list.filter { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// swift.org toolchains need the macOS SDK named explicitly.
    static let sdkPath: String? = {
        let output = run("/usr/bin/xcrun", ["--show-sdk-path"])
        return output.status == 0 ? output.text.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }()

    static func typecheckArguments(_ file: URL) -> [String] {
        var args = ["-typecheck", file.path, "-I", moduleDirectory?.path ?? "."]
        #if os(macOS)
        args += ["-target", "arm64-apple-macos15"]
        if let sdk = sdkPath { args += ["-sdk", sdk] }
        #endif
        for map in moduleMaps { args += ["-Xcc", "-fmodule-map-file=\(map)"] }
        return args
    }

    /// The compiler that type-checks `control`; nil when none can load the modules.
    static func compiler(passing control: String) -> String? {
        let file = writeTemp(control)
        return compilers.first { run($0, typecheckArguments(file)).status == 0 }
    }

    /// Why each candidate compiler failed the control, for the failure message.
    static func diagnose(_ control: String) -> String {
        let file = writeTemp(control)
        var report = "products: \(productsDirectory?.path ?? "nil"), modules: \(moduleDirectory?.path ?? "nil"), maps: \(moduleMaps.count)\n"
        for compiler in compilers {
            let output = run(compiler, typecheckArguments(file))
            report += "\(compiler): \(output.status)\n" + output.text.split(separator: "\n").prefix(3).joined(separator: "\n") + "\n"
        }
        return report
    }

    static func typecheck(_ source: String, with compiler: String) -> Output {
        run(compiler, typecheckArguments(writeTemp(source)))
    }

    /// Compiles `source` together with SwiftAstroShared's own sources into an executable and
    /// runs it, so generated route code is exercised, not just type-checked.
    static func runWithShared(_ source: String, with compiler: String) -> Output {
        let file = writeTemp(source.replacingOccurrences(of: "import SwiftAstroShared\n", with: ""), name: "main.swift")
        let shared = packageRoot.appending(path: "Sources/SwiftAstroShared")
        let sharedFiles = ((try? FileManager.default.contentsOfDirectory(atPath: shared.path)) ?? [])
            .filter { $0.hasSuffix(".swift") }.map { shared.appending(path: $0).path }
        let binary = file.deletingLastPathComponent().appending(path: "snippet")
        var args = [file.path] + sharedFiles + ["-o", binary.path]
        #if os(macOS)
        args += ["-target", "arm64-apple-macos15"]
        if let sdk = sdkPath { args += ["-sdk", sdk] }
        #endif
        let compiled = run(compiler, args)
        guard compiled.status == 0 else { return compiled }
        return run(binary.path, [])
    }

    static var codegenTool: URL? {
        guard let products = productsDirectory else { return nil }
        let tool = products.appending(path: "SwiftAstroCodegen")
        return FileManager.default.isExecutableFile(atPath: tool.path) ? tool : nil
    }
}
