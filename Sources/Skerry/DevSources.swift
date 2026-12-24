import Foundation
import SkerryShared

/// Under `skerry dev`, `Public/` files are read from the source folder instead of the copy
/// the last compile made, so editing one needs no compile: the tool runs the same program
/// again. Outside `dev` the folders are empty and nothing changes.
enum DevSources {
    /// `Public/` folders by target name.
    static let folders = parse(ProcessInfo.processInfo.environment[DevReload.publicVariable])

    static func parse(_ json: String?) -> [String: String] {
        guard let json, let folders = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8)) else { return [:] }
        return folders
    }

    /// The source file's contents when they differ from the bundled copy at `bundled`, which
    /// is `…/<package>_<target>.bundle/Public/<source>` (`.resources` on Linux).
    static func edited(_ source: String, bundled: URL?, folders: [String: String]) -> Data? {
        guard !folders.isEmpty, let bundled else { return nil }
        let suffix = "/Public/" + source
        guard bundled.path.hasSuffix(suffix) else { return nil }
        let bundle = bundled.path.dropLast(suffix.count).split(separator: "/")
            .last { $0.hasSuffix(".bundle") || $0.hasSuffix(".resources") }
        guard let bundle, let dot = bundle.lastIndex(of: ".") else { return nil }
        let name = bundle[..<dot]
        // The longest match, since a target's name may end with another's.
        guard let target = folders.keys.filter({ name.hasSuffix("_" + $0) }).max(by: { $0.count < $1.count }),
              let folder = folders[target],
              let data = try? Data(contentsOf: URL(fileURLWithPath: folder, isDirectory: true).appending(path: source))
        else { return nil }
        return data == (try? Data(contentsOf: bundled)) ? nil : data
    }
}
