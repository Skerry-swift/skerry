import Foundation

/// What a save under `skerry dev` needs.
public enum DevChange: Equatable, Sendable {
    /// Compile, then run the site again.
    case compile
    /// Only the contents of files in `Public/` changed, which the site reads from there under
    /// `dev`: run it again. With only stylesheets among them, pages can stay loaded.
    case publicFiles(stylesOnly: Bool)

    /// Compares two snapshots of the watched files: path to modification date. A file added
    /// to or removed from `Public/` changes the generated symbols, so it needs the compiler.
    public init?(from before: [String: Date], to after: [String: Date], publicFolders: some Collection<String>) {
        guard before != after else { return nil }
        let changed = after.filter { before[$0.key] != $0.value }.keys
        let sameFiles = before.count == after.count && before.keys.allSatisfy { after[$0] != nil }
        guard sameFiles, changed.allSatisfy({ path in publicFolders.contains { path.hasPrefix($0 + "/") } }) else {
            self = .compile
            return
        }
        self = .publicFiles(stylesOnly: changed.allSatisfy { $0.hasSuffix(".css") })
    }
}
