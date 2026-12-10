/// A page's own security needs, on top of the site's `SecurityPolicy`:
///
///     struct PlaygroundPage: PrerenderedPage {
///         static let security = PageSecurity.crossOriginIsolated   // COOP + COEP require-corp
///     }
///
/// Cross-origin isolation unlocks `SharedArrayBuffer` for threaded Wasm islands. The
/// default `require-corp` works in every engine; `credentialless` loads cross-origin images
/// without CORP but Safari does not support it, so it is an explicit opt-in
/// (FACT-CHECK.md row 7). Phase 5's island loader should still check `crossOriginIsolated`
/// and fall back to a single-threaded island when it is false.
public struct PageSecurity: Sendable, Equatable {
    public enum EmbedderPolicy: String, Sendable {
        case requireCorp = "require-corp"
        /// Not supported in Safari; pages are not isolated there.
        case credentialless
    }

    let embedderPolicy: EmbedderPolicy?

    /// No extra headers.
    public static let standard = PageSecurity(embedderPolicy: nil)

    /// COOP `same-origin` and COEP `require-corp`.
    public static let crossOriginIsolated = PageSecurity(embedderPolicy: .requireCorp)

    /// COOP `same-origin` and the chosen COEP value.
    public static func crossOriginIsolated(_ policy: EmbedderPolicy) -> PageSecurity {
        PageSecurity(embedderPolicy: policy)
    }

    var isIsolated: Bool { embedderPolicy != nil }
}
