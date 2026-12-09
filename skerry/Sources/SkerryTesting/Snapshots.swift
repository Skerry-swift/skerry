import Foundation

/// Compares `actual` with `__Snapshots__/<name>` next to the calling test file. A missing
/// snapshot, or `SNAPSHOT_RECORD=1` in the environment, writes the file and reports it, so
/// a fresh snapshot is never a silent pass. Returns nil on a match, else a message.
public func snapshotMismatch(_ actual: String, named name: String, testFile: StaticString = #filePath) -> String? {
    let directory = URL(fileURLWithPath: "\(testFile)").deletingLastPathComponent().appending(path: "__Snapshots__")
    let url = directory.appending(path: name)
    let record = ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"] == "1"
    if !record, let expected = try? String(contentsOf: url, encoding: .utf8) {
        if expected == actual { return nil }
        let a = Array(actual), e = Array(expected)
        let index = zip(a, e).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(a.count, e.count)
        let context = { (s: [Character]) in String(s[max(0, index - 60)..<min(s.count, index + 60)]) }
        return "Snapshot \(name) differs at character \(index).\nexpected: …\(context(e))…\nactual:   …\(context(a))…\nRe-run with SNAPSHOT_RECORD=1 to accept."
    }
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? actual.write(to: url, atomically: true, encoding: .utf8)
    return record ? nil : "Recorded new snapshot \(name); check it in and re-run."
}
