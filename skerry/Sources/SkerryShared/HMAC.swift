/// HMAC-SHA256 (RFC 2104) on top of ``SHA256``, for signed cookies and form tokens without
/// swift-crypto.
public enum HMAC {
    private static let blockSize = 64

    /// Returns the 32-byte MAC of `message` under `key`.
    public static func sha256(key: some Collection<UInt8>, message: some Collection<UInt8>) -> [UInt8] {
        var block = key.count > blockSize ? SHA256.hash(key) : Array(key)
        block += [UInt8](repeating: 0, count: blockSize - block.count)
        let inner = SHA256.hash(block.map { $0 ^ 0x36 } + Array(message))
        return SHA256.hash(block.map { $0 ^ 0x5c } + inner)
    }

    /// Compares two MACs in time that depends only on their lengths, so a mismatch does not
    /// reveal how many leading bytes were right.
    public static func equal(_ a: some Collection<UInt8>, _ b: some Collection<UInt8>) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (x, y) in zip(a, b) { difference |= x ^ y }
        return difference == 0
    }
}
