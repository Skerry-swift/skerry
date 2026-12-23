import Foundation
import Skerry

/// Who may call an action with JSON.
public enum APIAccess: Sendable {
    /// Nobody: the action is only for forms.
    case none
    /// Callers with a valid bearer token, and the site's own pages.
    case bearer
    /// Anyone, within the action's rate limit per address.
    case anonymous
}

/// Who a bearer token belongs to.
public struct AccessToken: Sendable, Equatable {
    /// An account or key name. Each has its own rate limit.
    public let subject: String

    public init(subject: String) {
        self.subject = subject
    }
}

/// How an action's caller proved who they are.
public enum Auth: Sendable {
    case anonymous
    /// The site's cookies, which browsers also send when another site posts, so it comes with
    /// proof that the CSRF token was checked.
    case session(Session, csrf: CSRFVerified)
    /// An `Authorization` header, which another site cannot make a browser send.
    case bearer(AccessToken)
}

/// Proof that a request's CSRF token was checked. Only the framework can make one.
public struct CSRFVerified: Sendable {
    init() {}
}

/// JSON calls to the site's actions, for apps, scripts and agents:
///
///     site.actionsAPI = ActionsAPI(keys: ["ios-app": env.appKey])
///
///     curl https://example.com/api/subscribe -H 'Authorization: Bearer …' \
///       -H 'Content-Type: application/json' -d '{"email": "ada@example.com"}'
///
/// Each action answers at `/api/<name>` with the same handler, validation and rate limit as
/// its form, and `/api/openapi.json` describes them. A call with a bearer token needs no CSRF
/// token, and any cookies it carries are ignored; a call with the site's cookies needs one.
public struct ActionsAPI: Sendable {
    let root: String
    let version: String
    let authenticate: @Sendable (String) async throws -> AccessToken?
    private var keyProblems: [String] = []

    /// `authenticate` returns who a token belongs to, or nil to refuse it.
    public init(path: String = "/api/", version: String = "1.0.0", authenticate: @escaping @Sendable (_ token: String) async throws -> AccessToken?) {
        self.root = path
        self.version = version
        self.authenticate = authenticate
    }

    /// Accepts fixed keys, by the name of who has them.
    public init(path: String = "/api/", version: String = "1.0.0", keys: [String: Secret]) {
        self.init(path: path, version: version) { token in
            // Every key is compared, and in constant time, so timing says nothing.
            var match: AccessToken?
            for (subject, key) in keys where HMAC.equal(HMAC.sha256(key: [], message: Array(token.utf8)), HMAC.sha256(key: [], message: Array(key.reveal().utf8))) {
                match = AccessToken(subject: subject)
            }
            return match
        }
        keyProblems = keys.filter { $0.value.reveal().utf8.count < ActionsExtension.minimumKeyLength }.map {
            "site.actionsAPI: the key \($0.value.key) needs at least \(ActionsExtension.minimumKeyLength) characters; make one with `openssl rand -base64 32`"
        }
    }

    var problems: [String] {
        keyProblems + (root.hasPrefix("/") && root.hasSuffix("/") && root.utf8.count > 1 ? [] : ["site.actionsAPI: the path \"\(root)\" needs a slash at both ends and a name between them"])
    }

    func path(of action: String) -> String { root + action }
    var descriptionPath: String { root + "openapi.json" }
}

/// A CSRF token for scripts on the site's own pages that call an action with JSON, to send as
/// `X-CSRF-Token`. Forms carry their own. Only in on-demand pages; nil elsewhere.
public enum ActionToken {
    public static func current<Input, Failure>(for action: Action<Input, Failure>) -> String? {
        FormMarkup.apiToken(for: action.name)
    }
}

/// An action's fields and errors without their types.
public struct ActionDescription: Sendable {
    struct Field: Sendable {
        let name: String, label: String, kind: FieldKind, required: Bool, minLength: Int, maxLength: Int
        /// In bytes, for a file.
        let maxSize: Int
    }

    let access: APIAccess
    let fields: [Field]
    var hasFiles: Bool { fields.contains { $0.kind == .file } }
    /// Code and message of every error a call can get for its input.
    let errors: [(code: String, message: String)]
}

extension Action {
    public var description: ActionDescription {
        var errors = Failure.allCases.map { (code: $0.rawValue, message: $0.message) }
        for field in Input.fields {
            for violation in field.possibleViolations where Failure.error(for: violation, in: field.name) == nil {
                errors.append((field.name + "." + violation.code, violation.message(label: field.label)))
            }
        }
        return ActionDescription(
            access: access,
            fields: Input.fields.map { .init(name: $0.name, label: $0.label, kind: $0.kind, required: $0.required, minLength: $0.minLength, maxLength: $0.maxLength, maxSize: $0.maxSize.bytes) },
            errors: errors
        )
    }
}

extension ActionsExtension {
    /// JSON cannot carry a file, so an action that takes one is only for forms.
    private var callable: [any SiteAction] {
        actions.filter { !$0.description.hasFiles }.filter { if case .none = $0.description.access { false } else { true } }
    }

    public func respond(to path: String, request: RequestInfo, context: ExtensionServeContext) async -> ServedResponse? {
        guard let api, path.hasPrefix(api.root) else { return nil }
        if path == api.descriptionPath {
            return Self.json(200, OpenAPI.document(for: callable, api: api, title: context.siteName, server: context.baseURL), cache: "public, max-age=300")
        }
        guard callable.contains(where: { api.path(of: $0.name) == path }) else { return nil }
        return Self.problem(405, "Actions take POST.", code: "methodNotAllowed", headers: [("Allow", "POST")])
    }

    /// A JSON call. The credential alone decides whether it needs a CSRF token.
    public func respond(toPost request: RequestInfo, at path: String, context: ExtensionServeContext) async -> ServedResponse? {
        guard let api, path.hasPrefix(api.root) else { return nil }
        guard let action = callable.first(where: { api.path(of: $0.name) == path }) else {
            return Self.problem(404, "There is no such action.", code: "notFound")
        }
        warnAboutProxies(request, log: context.log)
        let cookies = cookies(stage: context.stage)
        let now = state.now()
        let client = RateLimiter.client(request, trustedProxies: trustedProxies)

        let credential: ActionContext.Credential, gate: ActionPost.Gate
        var known: Session?
        var asking = request, values = ContextValues()
        if let authorization = request.header("authorization") {
            // Wrong tokens never fall back to the cookie, and guessing is limited.
            let parts = authorization.split(separator: " ", maxSplits: 1).map(String.init)
            var token: AccessToken?
            if parts.count == 2, parts[0].lowercased() == "bearer" {
                do {
                    token = try await api.authenticate(parts[1].trimmingCharacters(in: .whitespaces))
                } catch {
                    context.log("checking a bearer token failed: \(error)")
                    return Self.problem(500, Refusal.messages[Refusal.failedCode]!, code: Refusal.failedCode)
                }
            }
            guard let token else {
                guard state.limiter.allows("bearer " + client, Protection(limit: 30), now: now) else { return Self.limited(600) }
                return Self.problem(401, "The bearer token is not valid.", code: "invalidToken", headers: [("WWW-Authenticate", "Bearer error=\"invalid_token\"")])
            }
            credential = .bearer(token)
            // Its cookies count for nothing, for middleware and the handler too.
            asking = request.removingHeaders("cookie")
            values[AccessTokenKey.self] = token
            gate = .open(rateKey: "bearer " + token.subject)
        } else {
            guard OriginCheck.passes(request, baseURL: context.baseURL) else {
                return Self.problem(403, Refusal.crossSite.message, code: Refusal.crossSite.code)
            }
            if request.cookie(cookies.sessionName) != nil {
                known = cookies.session(in: request, now: now)
                credential = .session
                gate = .token(request.header("x-csrf-token"), path: path, sessionIsValid: known != nil)
            } else if case .anonymous = action.description.access {
                credential = .anonymous
                gate = .open(rateKey: client)
            } else {
                return Self.problem(401, "This action needs a bearer token.", code: "unauthorized", headers: [("WWW-Authenticate", "Bearer")])
            }
        }

        let type = request.header("content-type")?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased()
        guard type == "application/json" else { return Self.problem(415, "Send application/json.", code: "unsupportedMediaType") }
        guard let body = try? JSONDecoder().decode([String: Scalar].self, from: request.body) else {
            return Self.problem(400, "The body is not a JSON object.", code: "badRequest")
        }
        var fields: [String: String] = [:], mistyped = Set<String>()
        let expected = Dictionary(action.description.fields.map { ($0.name, $0.kind) }, uniquingKeysWith: { a, _ in a })
        for (name, value) in body.sorted(by: { $0.key < $1.key }) {
            guard let kind = expected[name] else {
                return Self.problem(400, "There is no such field.", code: "unknownField", field: name)
            }
            switch (value, kind) {
            case (.null, _): break
            case (.bool(let value), .checkbox): fields[name] = value ? "on" : ""
            case (.string(let value), .text), (.string(let value), .multiline): fields[name] = value
            default: mistyped.insert(name)
            }
        }

        func refused(_ error: PageError, _ headers: [(String, String)] = []) -> ServedResponse {
            switch error {
            case .unauthorized:
                // A valid token has already said who is calling.
                if case .bearer = credential { return Self.problem(403, "This caller may not do that.", code: "forbidden", headers: headers) }
                return Self.problem(401, "This action needs you to sign in.", code: "unauthorized", headers: [("WWW-Authenticate", "Bearer")] + headers)
            case .forbidden: return Self.problem(403, "This caller may not do that.", code: "forbidden", headers: headers)
            case .notFound: return Self.problem(404, "Not found.", code: "notFound", headers: headers)
            case .redirect(let route, _): return Self.problem(403, "This caller has to go to \(context.baseURL + route.path) first.", code: "forbidden", headers: headers)
            }
        }
        let visitor: Visitor
        do {
            visitor = try await context.visitor(asking, values)
        } catch let error as PageError {
            return refused(error)
        } catch {
            context.log("middleware failed: \(error)")
            return Self.problem(500, Refusal.messages[Refusal.failedCode]!, code: Refusal.failedCode)
        }
        let actionContext = ActionContext(route: nil, session: known ?? Session(now: now), credential: credential, cache: context.cache, visitor: visitor)
        let before = actionContext.session
        let outcome = await action.run(ActionPost(fields: fields, context: actionContext, visitor: visitor, mistyped: mistyped, gate: gate, settings: self, log: context.log))

        var headers: [(String, String)] = []
        if case .session = credential {
            guard let (_, changes) = cookies.headers(for: actionContext.session, known: known, now: now) else {
                context.log("action \(action.name) put more in the session than a cookie holds; keep an id in it and the rest on the server")
                return Self.problem(500, Refusal.messages[Refusal.failedCode]!, code: Refusal.failedCode)
            }
            // A refused call with a dead cookie gets no new session.
            if known != nil { headers = changes }
        } else if actionContext.session != before {
            context.log("action \(action.name) changed the session of a JSON call that has none; return a token with .redirect(to:returning:) instead")
        }

        func success(_ route: any Routable, _ data: (any Encodable & Sendable)?) -> ServedResponse {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                encoder.dateEncodingStrategy = .iso8601
                return Self.json(200, try encoder.encode(Success(next: context.baseURL + route.path, data: data.map(AnyEncodable.init))), headers: headers)
            } catch {
                context.log("action \(action.name) returned data that does not encode: \(error)")
                return Self.problem(500, Refusal.messages[Refusal.failedCode]!, code: Refusal.failedCode, headers: headers)
            }
        }
        switch outcome.kind {
        case .success(let result): return success(result.route, result.data)
        case .page(.redirect(let route, _)): return success(route, nil)
        case .page(let error): return refused(error, headers)
        case .refused(let refusal):
            if refusal == .rateLimited { return Self.limited(outcome.retryAfter ?? 60) }
            return Self.problem(refusal.status, refusal.message, code: refusal.code, headers: headers)
        case .failure(let code, let status):
            if let seconds = outcome.retryAfter { headers.append(("Retry-After", String(seconds))) }
            return Self.problem(status, action.message(for: code)?.message ?? Refusal.messages[Refusal.failedCode]!, code: code, field: action.message(for: code)?.field, headers: headers)
        }
    }

    private struct Success: Encodable {
        let next: String
        let data: AnyEncodable?
    }

    private struct AnyEncodable: Encodable {
        let value: any Encodable
        func encode(to encoder: any Encoder) throws { try value.encode(to: encoder) }
    }

    /// The values a field can have; anything else is `other`, which no field accepts.
    private enum Scalar: Decodable {
        case null, bool(Bool), string(String), other

        init(from decoder: any Decoder) throws {
            guard let container = try? decoder.singleValueContainer() else { self = .other; return }
            if container.decodeNil() { self = .null }
            else if let value = try? container.decode(Bool.self) { self = .bool(value) }
            else if let value = try? container.decode(String.self) { self = .string(value) }
            else { self = .other }
        }
    }

    private static func json(_ status: Int, _ body: Data, type: String = "application/json", cache: String = "no-store", headers: [(String, String)] = []) -> ServedResponse {
        ServedResponse(status: status, headers: [("Content-Type", type), ("Cache-Control", cache), ("X-Content-Type-Options", "nosniff")] + headers, body: body)
    }

    private static func limited(_ seconds: Int) -> ServedResponse {
        problem(429, Refusal.rateLimited.message, code: Refusal.rateLimited.code, headers: [("Retry-After", String(seconds))])
    }

    /// An RFC 9457 problem, with the error's `code` and the `field` it is about.
    private static func problem(_ status: Int, _ title: String, code: String, field: String? = nil, headers: [(String, String)] = []) -> ServedResponse {
        struct Problem: Encodable { let title: String, status: Int, code: String, field: String? }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = (try? encoder.encode(Problem(title: title, status: status, code: code, field: field))) ?? Data("{}".utf8)
        return json(status, body, type: "application/problem+json", headers: headers)
    }
}

/// An OpenAPI 3.1 description of a site's actions.
enum OpenAPI {
    static func document(for actions: [any SiteAction], api: ActionsAPI, title: String, server: String) -> Data {
        var paths: [String: Any] = [:]
        for action in actions {
            let description = action.description
            var properties: [String: Any] = [:]
            for field in description.fields {
                var schema: [String: Any] = ["title": field.label]
                switch field.kind {
                case .checkbox:
                    schema["type"] = "boolean"
                    if field.required { schema["const"] = true }
                case .text(let type):
                    schema["type"] = "string"
                    if type == "email" { schema["format"] = "email" }
                    if type == "url" { schema["format"] = "uri" }
                    if type == "password" { schema["writeOnly"] = true }
                case .multiline, .file:
                    schema["type"] = "string"
                }
                if field.kind != .checkbox {
                    schema["maxLength"] = field.maxLength
                    let least = max(field.minLength, field.required ? 1 : 0)
                    if least > 0 { schema["minLength"] = least }
                }
                properties[field.name] = schema
            }
            var input: [String: Any] = ["type": "object", "properties": properties, "additionalProperties": false]
            let required = description.fields.filter(\.required).map(\.name)
            if !required.isEmpty { input["required"] = required }

            func problem(_ text: String) -> [String: Any] {
                ["description": text, "content": ["application/problem+json": ["schema": ["$ref": "#/components/schemas/Problem"]]]]
            }
            var failed = problem(description.errors.map { "`\($0.code)`: \($0.message)" }.joined(separator: "\n\n"))
            failed["content"] = ["application/problem+json": ["schema": ["allOf": [
                ["$ref": "#/components/schemas/Problem"], ["properties": ["code": ["enum": description.errors.map(\.code)]]],
            ]]]]
            let anonymous: [[String: Any]] = if case .anonymous = description.access { [[:]] } else { [] }
            paths[api.path(of: action.name)] = ["post": [
                "operationId": action.name,
                "security": [["bearer": [Any]()]] + anonymous,
                "requestBody": ["required": true, "content": ["application/json": ["schema": input]]],
                "responses": [
                    "200": ["description": "Done.", "content": ["application/json": ["schema": ["$ref": "#/components/schemas/Success"]]]],
                    "400": problem("The body is not a JSON object, or has an unknown field."),
                    "401": problem("The bearer token is missing or not valid."),
                    "403": problem("The call was refused."),
                    "415": problem("The body is not application/json."),
                    "422": failed,
                    "429": problem("Too many calls. `Retry-After` says how long to wait."),
                    "500": problem("Something went wrong."),
                ],
            ] as [String: Any]]
        }
        let document: [String: Any] = [
            "openapi": "3.1.0",
            "info": ["title": title, "version": api.version],
            "servers": [["url": server]],
            "paths": paths,
            "components": [
                "securitySchemes": ["bearer": ["type": "http", "scheme": "bearer"]],
                "schemas": [
                    "Success": [
                        "type": "object", "required": ["next"],
                        "properties": ["next": ["type": "string", "format": "uri", "description": "The page a form post goes to."], "data": ["description": "What the action returned, if anything."]],
                    ] as [String: Any],
                    "Problem": [
                        "type": "object", "required": ["title", "status", "code"],
                        "properties": ["title": ["type": "string"], "status": ["type": "integer"], "code": ["type": "string"], "field": ["type": "string"]],
                    ] as [String: Any],
                ],
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: document, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    }
}
