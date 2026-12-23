import Foundation
import Skerry
import Synchronization

/// Forms and actions for a site, plugged into the core as a ``SiteExtension``. Sites without
/// forms never import this module, so they don't compile it.
///
///     var site = Site(...)
///     site.actions = [subscribe]
///     site.sessionKey = env.sessionKey
public struct ActionsExtension: SiteExtension {
    public var actions: [any SiteAction] = []
    public var sessionKey: Secret?
    public var sessionLifetime: Duration = .seconds(12 * 3600)
    public var trustedProxies = 0
    public var api: ActionsAPI?
    /// Shared by every copy of the site.
    let state = ActionsState()

    static let minimumKeyLength = 32

    var signer: Signer {
        guard let sessionKey else { return Signer(key: state.temporaryKey) }
        return Signer(key: Array(sessionKey.reveal().utf8))
    }

    func cookies(stage: Stage) -> ActionCookies {
        ActionCookies(signer: signer, secure: stage != .development, sessionLifetime: max(60, Int(sessionLifetime.components.seconds)))
    }

    public func problems(stage: Stage, serving: Bool) -> [String] {
        var problems = actions.flatMap(\.problems) + (api?.problems ?? [])
        for (name, count) in Dictionary(grouping: actions, by: \.name).mapValues(\.count) where count > 1 {
            problems.append("site.actions has \(count) actions named \(name)")
        }
        if let sessionKey, sessionKey.reveal().utf8.count < Self.minimumKeyLength {
            problems.append("site.sessionKey (\(sessionKey.key)) needs at least \(Self.minimumKeyLength) characters; make one with `openssl rand -base64 32`")
        }
        if serving, stage != .development, sessionKey == nil, !actions.isEmpty {
            problems.append("site.actions needs site.sessionKey, the secret that signs sessions and forms; make one with `openssl rand -base64 32` and read it from the environment with EnvReader.secret")
        }
        return problems.sorted()
    }

    public func respond(toPost request: RequestInfo, context: ExtensionPostContext) async -> ServedResponse? {
        guard !actions.isEmpty else { return nil }
        guard OriginCheck.passes(request, baseURL: context.baseURL) else { return Self.refused(.crossSite) }
        let type = request.header("content-type")?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
        let posted: [String: String]?
        var upload = UploadReceiver.Result()
        if let receiver = request.receiver as? UploadReceiver {
            upload = await receiver.finish()
            if let failure = upload.failure {
                context.log("\(context.route.path) could not store a file: \(failure)")
                return await context.errorResponse()
            }
            if upload.isTooLarge { return Self.plain(413, "Content Too Large") }
            posted = upload.isMalformed ? nil : upload.fields
        } else {
            guard type == "application/x-www-form-urlencoded" else { return Self.plain(415, "Unsupported Media Type") }
            posted = FormBody.parse(request.body)
        }
        guard let fields = posted, let action = actions.first(where: { $0.name == fields["_action"] }) else {
            return Self.plain(400, "Bad Request")
        }

        let cookies = cookies(stage: context.stage)
        let now = state.now()
        let known = cookies.session(in: request, now: now)
        let path = context.route.path
        let enhanced = request.header("x-enhanced") == "1"
        /// 303 for a form post. The enhancer navigates itself: a `fetch` would follow the
        /// redirect and hide where it went.
        func go(to location: String, _ headers: [(String, String)]) -> ServedResponse {
            enhanced
                ? ServedResponse(status: 200, headers: headers + [("X-Location", context.basePath + location)], body: Data())
                : ServedResponse(status: 303, headers: headers + [("Location", location)], body: Data())
        }
        func answer(_ error: PageError, _ headers: [(String, String)] = [("Cache-Control", "no-store")]) -> ServedResponse {
            switch error {
            case .redirect(let route, _): go(to: route.path, headers)
            case .unauthorized: context.signIn.map { go(to: $0.path, headers) } ?? Self.plain(401, "Unauthorized", headers)
            case .forbidden: Self.plain(403, "Forbidden", headers)
            case .notFound: Self.plain(404, "Not Found", headers)
            }
        }

        let visitor: Visitor
        do {
            if let receiver = request.receiver as? UploadReceiver { visitor = try receiver.visitor.get() } else { visitor = try await context.visitor(request) }
        } catch let error as PageError {
            return answer(error)
        } catch {
            context.log("middleware failed: \(error)")
            return await context.errorResponse()
        }
        let actionContext = ActionContext(route: context.route, session: known ?? Session(now: now), credential: .session, cache: context.cache, visitor: visitor)
        let outcome = await action.run(ActionPost(
            fields: fields, files: upload.files, context: actionContext, visitor: visitor, refusal: upload.refusal, gate: .token(fields["_token"], path: path, sessionIsValid: known != nil), settings: self, log: context.log
        ))

        warnAboutProxies(request, log: context.log)

        guard let (session, sessionHeaders) = cookies.headers(for: actionContext.session, known: known, now: now) else {
            context.log("action \(action.name) put more in the session than a cookie holds; keep an id in it and the rest on the server")
            return await context.errorResponse()
        }
        var headers = [("Cache-Control", "no-store")] + sessionHeaders

        let retry = outcome.retryAfter.map { [("Retry-After", String($0))] } ?? []
        let code: String, status: Int
        switch outcome.kind {
        case .success(let result):
            return go(to: result.route.path, headers)
        case .page(let error):
            return answer(error, headers)
        case .refused(let refusal):
            guard enhanced else { return Self.refused(refusal, headers + retry) }
            (code, status) = (refusal.code, refusal.status)
        case .failure(let failure, let failureStatus):
            if failure == Refusal.failedCode, !enhanced { return await context.errorResponse() }
            (code, status) = (failure, failureStatus)
        }

        let seconds = Int(now.timeIntervalSince1970)
        let flash = ActionCookies.Flash(action: action.name, path: path, values: outcome.values, issued: outcome.issued ?? seconds, sent: seconds)
        let query = Self.query(of: path, error: code, form: action.name)
        if enhanced, let form = await fragment(of: action.name, query: query, flash: flash, session: session, request: request, cookies: cookies, context: context) {
            headers += form.headers + retry
            headers += [("Content-Type", "text/html; charset=utf-8"), ("X-Content-Type-Options", "nosniff"), ("X-Form", action.name)]
            return ServedResponse(status: status, headers: headers, body: Data(form.html.utf8))
        }
        headers.append(cookies.setCookie(cookies.flashName, cookies.sealed(flash, session: session, limited: true), maxAge: ActionCookies.flashLifetime))
        return go(to: String(path.prefix { $0 != "?" }) + "?" + query, headers)
    }

    /// How many forms with files one address may start to send in 10 minutes, over all actions.
    static let uploadProtection = Protection(limit: 30)

    public func receiver(for request: RequestInfo, context: ExtensionPostContext) async -> (any BodyReceiver)? {
        let withFiles = actions.filter { $0.description.hasFiles }
        guard !withFiles.isEmpty, OriginCheck.passes(request, baseURL: context.baseURL),
              let parser = MultipartParser(contentType: request.header("content-type") ?? "") else { return nil }
        let result: Result<Visitor, any Error>
        do { result = .success(try await context.visitor(request)) } catch { result = .failure(error) }
        let known = cookies(stage: context.stage).session(in: request, now: state.now())
        let path = context.route.path
        let client = RateLimiter.client(request, trustedProxies: trustedProxies)
        let largest = withFiles.map { $0.description.fields.reduce(0) { $0 + $1.maxSize } }.max() ?? 0
        return UploadReceiver(parser: parser, visitor: result, largestForm: largest) { fields in
            // The action checks all of this again and explains it; here it only decides
            // whether anything is worth writing to disk.
            guard case .success(let visitor) = result, let known, let action = withFiles.first(where: { $0.name == fields["_action"] }),
                  FormToken(action: action.name, path: path, session: known).issued(fields["_token"], signer: signer, now: state.now()) != nil else { return ([:], nil) }
            do {
                for requirement in action.requirements { try await requirement.check(visitor) }
            } catch {
                return ([:], nil)
            }
            guard state.limiter.allows("upload " + client, Self.uploadProtection, now: state.now()) else { return ([:], .rateLimited) }
            return (Dictionary(action.description.fields.filter { $0.kind == .file }.map { ($0.name, $0.maxSize) }, uniquingKeysWith: { a, _ in a }), nil)
        }
    }

    func warnAboutProxies(_ request: RequestInfo, log: (String) -> Void) {
        if trustedProxies == 0, request.header("x-forwarded-for") != nil, state.warnsAboutProxies() {
            log("a post came with X-Forwarded-For, which site.trustedProxies = 0 ignores; if a proxy adds it, every visitor shares one rate limit until you set site.trustedProxies")
        }
    }

    /// The form as the page shows it after the error, taken from the page itself, so the
    /// enhanced and plain versions cannot differ.
    private func fragment(
        of action: String, query: String, flash: ActionCookies.Flash, session: Session, request: RequestInfo, cookies: ActionCookies, context: ExtensionPostContext
    ) async -> (html: String, headers: [(String, String)])? {
        guard let sealed = cookies.sealed(session) else { return nil }
        var headers = request.headers.filter { !["content-type", "content-length", "cookie", "if-none-match", "if-modified-since"].contains($0.key) }
        let others = (request.header("cookie") ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix(cookies.sessionName + "=") && !$0.hasPrefix(cookies.flashName + "=") }
        headers["cookie"] = (others + [
            cookies.sessionName + "=" + sealed,
            cookies.flashName + "=" + cookies.sealed(flash, session: session, limited: false),
        ]).joined(separator: "; ")
        let get = RequestInfo(method: "GET", headers: headers, query: query, clientAddress: request.clientAddress)
        // Text is escaped and forms cannot nest, so the first closing tag is the form's own.
        guard let page = await context.render(get),
              let start = page.html.range(of: "<form id=\"\(FormMarkup.id(action))\""),
              let end = page.html.range(of: "</form>", range: start.lowerBound..<page.html.endIndex) else { return nil }
        // The browser never got the flash cookie, so there is none to delete.
        let forwarded = page.responseHeaders.filter { !$0.1.hasPrefix(cookies.flashName + "=") }
        return (String(page.html[start.lowerBound..<end.upperBound]), forwarded)
    }

    /// The page's own query with the error added. `form` says which form it belongs to, since
    /// a page can have several.
    static func query(of path: String, error: String, form: String) -> String {
        let own = path.split(separator: "?", maxSplits: 1).dropFirst().first?.split(separator: "&").filter { !$0.hasPrefix("error=") && !$0.hasPrefix("form=") } ?? []
        return (own.map(String.init) + ["error=" + PercentEncoding.encode(error, allowed: .queryItem), "form=" + form]).joined(separator: "&")
    }

    private static func plain(_ status: Int, _ text: String, _ headers: [(String, String)] = [("Cache-Control", "no-store")]) -> ServedResponse {
        ServedResponse(status: status, headers: headers + [("Content-Type", "text/plain; charset=utf-8"), ("X-Content-Type-Options", "nosniff")], body: Data((text + "\n").utf8))
    }

    private static func refused(_ refusal: Refusal, _ headers: [(String, String)] = [("Cache-Control", "no-store")]) -> ServedResponse {
        plain(refusal.status, refusal.message + (refusal == .crossSite ? "" : " Go back to the form to try again."), headers)
    }
}

/// What a site's actions keep in memory: this process's rate limits, and a key for
/// development, where sessions may end with the process.
final class ActionsState: Sendable {
    let limiter = RateLimiter()
    let temporaryKey: [UInt8] = Array((RandomToken.make() + RandomToken.make()).utf8)
    private let clock = Mutex<@Sendable () -> Date>({ Date() })

    private let warned = Mutex(false)

    /// True the first time only.
    func warnsAboutProxies() -> Bool {
        warned.withLock { warned in
            defer { warned = true }
            return !warned
        }
    }

    var now: @Sendable () -> Date {
        get { clock.withLock { $0 } }
        set { clock.withLock { $0 = newValue } }
    }
}

extension Site {
    var actionsExtension: ActionsExtension { siteExtension(ActionsExtension.self) ?? ActionsExtension() }

    /// The actions the site's forms post to.
    public var actions: [any SiteAction] {
        get { actionsExtension.actions }
        set { var value = actionsExtension; value.actions = newValue; setSiteExtension(value) }
    }

    /// Lets programs call the site's actions with JSON, and describes them with OpenAPI. Off
    /// unless set.
    public var actionsAPI: ActionsAPI? {
        get { actionsExtension.api }
        set { var value = actionsExtension; value.api = newValue; setSiteExtension(value) }
    }

    /// The secret that signs sessions and forms, at least 32 characters. Every server instance
    /// needs the same one, and changing it signs everyone out. Development makes a temporary
    /// one; a production server refuses to start without it.
    public var sessionKey: Secret? {
        get { actionsExtension.sessionKey }
        set { var value = actionsExtension; value.sessionKey = newValue; setSiteExtension(value) }
    }

    /// How long a session lasts without a visit to a page with a form; 12 hours by default.
    public var sessionLifetime: Duration {
        get { actionsExtension.sessionLifetime }
        set { var value = actionsExtension; value.sessionLifetime = newValue; setSiteExtension(value) }
    }

    /// How many proxies in front of the server add to `X-Forwarded-For`. The default, 0,
    /// ignores the header, since visitors can send their own; behind a load balancer that
    /// makes every visitor share one rate limit, so set it to 1 there.
    public var trustedProxies: Int {
        get { actionsExtension.trustedProxies }
        set { var value = actionsExtension; value.trustedProxies = max(0, newValue); setSiteExtension(value) }
    }
}
