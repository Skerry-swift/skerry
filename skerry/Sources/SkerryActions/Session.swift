import Foundation
import Skerry
import Synchronization

/// A visitor's session: a random id and a few short values in a signed cookie, so any server
/// with the site's `sessionKey` can read it without storage. The visitor can read the values
/// but not change them, so never put a secret in one. A copy of the cookie stays valid until
/// it expires: keep the lifetime short, and check anything that can be revoked on the server.
///
///     let signIn = Action<SignInInput, SignInError>("sign-in") { input, context in
///         let user = try await verify(input)
///         context.session.rotate()
///         context.session["user"] = user.id
///         return .redirect(to: Route.account)
///     }
public struct Session: Sendable, Equatable {
    public private(set) var id: String
    /// When it was started or last renewed.
    public internal(set) var created: Date
    public private(set) var values: [String: String] = [:]
    var signedOut = false

    init(now: Date) {
        id = RandomToken.make()
        created = now
    }

    init(id: String, created: Date, values: [String: String]) {
        self.id = id
        self.created = created
        self.values = values
    }

    public subscript(key: String) -> String? {
        get { values[key] }
        set { values[key] = newValue }
    }

    /// Changes the id and keeps the values. Call it when someone signs in, so an id planted
    /// before then is worth nothing; forms rendered before it stop working.
    public mutating func rotate() {
        id = RandomToken.make()
    }

    /// Ends the session. The response deletes the cookie and sends `Clear-Site-Data`, which
    /// clears the site's cookies, storage and cached pages in the browser.
    public mutating func signOut() {
        id = RandomToken.make()
        values = [:]
        signedOut = true
    }
}

enum AccessTokenKey: ContextKey { typealias Value = AccessToken }

extension VisitorContext {
    /// The visitor's session, or nil when they have none yet, or came with a bearer token.
    /// Pages with a ``Form`` start one.
    public var session: Session? {
        let settings = siteExtension(ActionsExtension.self) ?? ActionsExtension()
        return settings.cookies(stage: stage).session(in: request, now: settings.state.now())
    }

    /// Whose bearer token a JSON call came with.
    public var accessToken: AccessToken? { values[AccessTokenKey.self] }
}

enum RandomToken {
    /// 128 random bits from the system's generator, in URL-safe base64.
    static func make() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<2).flatMap { _ in withUnsafeBytes(of: generator.next() as UInt64) { Array($0) } }
        return Data(bytes).base64URL
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        let base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4))
    }
}

/// Signs and checks what the browser holds for the site. Each purpose has its own label in
/// the signed text, so a value signed for one cannot be used as another.
struct Signer: Sendable {
    let key: [UInt8]

    func mac(_ purpose: String, _ parts: [String]) -> String {
        // Lengths keep the parts apart, whatever they contain.
        let message = ([purpose] + parts).map { "\($0.utf8.count):\($0)" }.joined()
        return Data(HMAC.sha256(key: key, message: Array(message.utf8))).base64URL
    }

    func verify(_ mac: String, _ purpose: String, _ parts: [String]) -> Bool {
        HMAC.equal(Array(mac.utf8), Array(self.mac(purpose, parts).utf8))
    }

    /// `payload.mac`, both URL-safe.
    func seal(_ value: some Encodable, purpose: String, bound: String = "") -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let payload = ((try? encoder.encode(value)) ?? Data()).base64URL
        return payload + "." + mac(purpose, [bound, payload])
    }

    func open<T: Decodable>(_ type: T.Type, _ sealed: String, purpose: String, bound: String = "") -> T? {
        let parts = sealed.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, verify(parts[1], purpose, [bound, parts[0]]), let data = Data(base64URL: parts[0]) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// The site's cookies: the session, and the one-time flash that carries a failed form's
/// values across the redirect.
struct ActionCookies: Sendable {
    /// Browsers may drop a cookie over 4,096 bytes, name and attributes included.
    static let maxValueSize = 3800
    static let flashLifetime = 300

    let signer: Signer
    /// `Secure` with the `__Host-` prefix, so no subdomain can set it. Off in development,
    /// where Safari refuses secure cookies on plain-http localhost.
    let secure: Bool
    let sessionLifetime: Int

    var sessionName: String { secure ? "__Host-skerry-session" : "skerry-session" }
    var flashName: String { secure ? "__Host-skerry-flash" : "skerry-flash" }

    private struct Stored: Codable {
        var i: String
        var c: Int
        var v: [String: String]
    }

    struct Flash: Codable {
        /// The form's action and page.
        var action: String
        var path: String
        var values: [String: String]
        /// When the first copy of the form was made, so a quick correction is not "too fast".
        var issued: Int
        var sent: Int
    }

    func session(in request: RequestInfo?, now: Date) -> Session? {
        guard let sealed = request?.cookie(sessionName), let stored = signer.open(Stored.self, sealed, purpose: "session") else { return nil }
        let age = Int(now.timeIntervalSince1970) - stored.c
        // A minute of slack for clocks that differ between servers.
        guard age >= -60, age < sessionLifetime else { return nil }
        return Session(id: stored.i, created: Date(timeIntervalSince1970: TimeInterval(stored.c)), values: stored.v)
    }

    /// True once half the lifetime has passed, when a page that uses the session renews it.
    func isStale(_ session: Session, now: Date) -> Bool {
        now.timeIntervalSince(session.created) > Double(sessionLifetime) / 2
    }

    /// Nil when the values are too big for a cookie.
    func sealed(_ session: Session) -> String? {
        let sealed = signer.seal(Stored(i: session.id, c: Int(session.created.timeIntervalSince1970), v: session.values), purpose: "session")
        return sealed.utf8.count <= Self.maxValueSize ? sealed : nil
    }

    /// The headers that bring the browser's cookie in line with the session a handler left;
    /// nil when it no longer fits in one.
    func headers(for session: Session, known: Session?, now: Date) -> (Session, [(String, String)])? {
        var session = session
        if session.signedOut {
            return (session, [setCookie(sessionName, "", maxAge: 0), ("Clear-Site-Data", "\"cache\", \"cookies\", \"storage\"")])
        }
        guard session != known else { return (session, []) }
        if session.id != known?.id { session.created = now }
        guard let sealed = sealed(session) else { return nil }
        return (session, [setCookie(sessionName, sealed, maxAge: sessionLifetime)])
    }

    func flash(in request: RequestInfo?, session: Session, now: Date) -> Flash? {
        guard let sealed = request?.cookie(flashName), let flash = signer.open(Flash.self, sealed, purpose: "flash", bound: session.id),
              Int(now.timeIntervalSince1970) - flash.sent < Self.flashLifetime else { return nil }
        return flash
    }

    /// Values that do not fit in a cookie are left out, longest first; `limited` is false for
    /// an enhanced request, which gets the form back without a cookie in between.
    func sealed(_ flash: Flash, session: Session, limited: Bool) -> String {
        var flash = flash
        while true {
            let sealed = signer.seal(flash, purpose: "flash", bound: session.id)
            guard limited, sealed.utf8.count > Self.maxValueSize,
                  let longest = flash.values.max(by: { ($0.value.utf8.count, $0.key) < ($1.value.utf8.count, $1.key) }) else { return sealed }
            flash.values[longest.key] = nil
        }
    }

    func setCookie(_ name: String, _ value: String, maxAge: Int) -> (String, String) {
        ("Set-Cookie", "\(name)=\(value); Path=/; Max-Age=\(maxAge); HttpOnly; SameSite=Lax" + (secure ? "; Secure" : ""))
    }
}
