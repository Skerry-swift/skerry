import Foundation
import SkerryShared

/// Under `skerry dev`, files in `Public/` and `Content/` are read from the source folder
/// instead of the copy the last compile made, so editing one needs no compile: the tool runs
/// the same program again. Outside `dev` there are no folders and nothing changes.
package enum DevSources {
    /// Source folders by target name.
    static let folders = parse(ProcessInfo.processInfo.environment[DevReload.sourcesVariable])

    static func parse(_ json: String?) -> [String: String] {
        guard let json, let folders = try? JSONDecoder().decode([String: String].self, from: Data(json.utf8)) else { return [:] }
        return folders
    }

    /// The source folder a resource bundle's `name` folder was copied from. A bundle is called
    /// `<package>_<target>.bundle`, or `.resources` on Linux.
    package static func folder(_ name: String, inBundle bundle: URL) -> URL? { folder(name, inBundle: bundle, folders: folders) }

    static func folder(_ name: String, inBundle bundle: URL, folders: [String: String]) -> URL? {
        guard !folders.isEmpty,
              let last = bundle.path.split(separator: "/").last(where: { $0.hasSuffix(".bundle") || $0.hasSuffix(".resources") }),
              let dot = last.lastIndex(of: ".") else { return nil }
        let stem = last[..<dot]
        // The longest match, since a target's name may end with another's.
        guard let target = folders.keys.filter({ stem.hasSuffix("_" + $0) }).max(by: { $0.count < $1.count }), let folder = folders[target] else { return nil }
        return URL(fileURLWithPath: folder, isDirectory: true).appending(path: name)
    }

    /// The contents of a `Public/` file in the source folder, when they differ from the copy
    /// at `bundled`.
    static func edited(_ source: String, bundled: URL?, folders: [String: String]) -> Data? {
        guard !folders.isEmpty, let bundled, bundled.path.hasSuffix("/Public/" + source),
              let folder = folder("Public", inBundle: bundled, folders: folders),
              let data = try? Data(contentsOf: folder.appending(path: source))
        else { return nil }
        return data == (try? Data(contentsOf: bundled)) ? nil : data
    }
}
