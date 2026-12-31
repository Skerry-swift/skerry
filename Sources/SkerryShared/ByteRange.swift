/// One `Range: bytes=…` request, which Safari needs to play a video.
package enum ByteRange {
    /// The bytes asked for, or nil to send the whole file: no header, or one this does not
    /// read (several ranges, another unit). An empty range cannot be satisfied.
    package static func resolve(_ header: String?, count: Int) -> Range<Int>? {
        guard let header, header.hasPrefix("bytes=") else { return nil }
        let parts = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let last = Int(parts[1]), last >= 0 else { return nil }
            return max(0, count - last)..<count
        }
        guard let first = Int(parts[0]), first >= 0 else { return nil }
        var end = count
        if !parts[1].isEmpty {
            guard let last = Int(parts[1]), last >= first else { return nil }
            if last < count { end = last + 1 }
        }
        return first < end ? first..<end : 0..<0
    }
}
