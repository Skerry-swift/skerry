import Foundation

/// What a save under `skerry dev` needs.
public enum DevChange: Equatable, Sendable {
    /// Compile, then run the site again.
    case compile
    /// Only files the site reads from its source folders under `dev` changed: the contents of
    /// files in `Public/`, or anything in `Content/`. Run it again. With only stylesheets
    /// among them, pages can stay loaded.
    case files(stylesOnly: Bool)

    /// Compares two snapshots of the watched files: path to modification date. A file added
    /// to or removed from `Public/` changes the generated symbols, so it needs the compiler.
    public init?(from before: [String: Date], to after: [String: Date], targetFolders: some Collection<String>) {
        guard before != after else { return nil }
        let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
        let skipsCompiler = changed.allSatisfy { path in
            let isSameFile = before[path] != nil && after[path] != nil
            return targetFolders.contains { path.hasPrefix($0 + "/Content/") || (isSameFile && path.hasPrefix($0 + "/Public/")) }
        }
        self = skipsCompiler ? .files(stylesOnly: changed.allSatisfy { $0.hasSuffix(".css") }) : .compile
    }
}
