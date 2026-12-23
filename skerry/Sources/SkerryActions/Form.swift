import Elementary
import Foundation
import Skerry

/// An action's form: a real `<form method="post">` with a label for every field, the field's
/// constraints, a CSRF token and the spam checks. After an error it shows the message, marks
/// and focuses the field, and puts back what was typed, except passwords.
///
///     Form(subscribe, submit: "Subscribe")
///
/// To arrange the fields yourself:
///
///     Form(subscribe) { form in
///         form.field(\.email)
///         SubmitButton("Subscribe")
///     }
///
/// It works without JavaScript. With it, a small script sends the form and swaps in the
/// answer without a page load. The page must be an `OnDemandPage`, since the token is made
/// for each visitor, and it is never cached.
public struct Form<Input: FormInput, Failure: FormError, Content: HTML>: HTML {
    let action: Action<Input, Failure>
    let content: Content

    public init(_ action: Action<Input, Failure>, @HTMLBuilder content: (FormFields<Input>) -> Content) {
        self.action = action
        self.content = content(FormFields())
    }

    public var body: some HTML {
        let state = FormMarkup.state(for: action)
        let id = FormMarkup.id(action.name)
        let path = PageRendering.currentPath ?? "/"
        let hasFiles = Input.fields.contains { $0.kind == .file }
        let hidden = PageRendering.generatedClass("sk-offscreen", css: ".sk-offscreen{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}")
        return Group {
            Elementary.form(attributes: [
                .id(id), .custom(name: "method", value: "post"), .action(PageRendering.href(path)), .custom(name: "data-sk-form", value: action.name),
            ] + (hasFiles ? [.custom(name: "enctype", value: "multipart/form-data")] : [])) {
                if let error = state.error, error.field == nil {
                    // Focusable, so the page opens at the message.
                    p(.id(id + "-error"), .custom(name: "role", value: "alert"), .tabindex(-1), .custom(name: "autofocus", value: nil)) { error.message }
                }
                Elementary.input(.custom(name: "type", value: "hidden"), .name("_action"), .value(action.name))
                Elementary.input(.custom(name: "type", value: "hidden"), .name("_token"), .value(state.token))
                div(.class(hidden), .custom(name: "aria-hidden", value: "true")) {
                    label(.custom(name: "for", value: id + "-" + action.honeypot)) { "Leave this field empty" }
                    Elementary.input(
                        .id(id + "-" + action.honeypot), .name(action.honeypot), .custom(name: "type", value: "text"),
                        .tabindex(-1), .custom(name: "autocomplete", value: "off")
                    )
                }
                content.environment(FormState.$current, state)
            }
            InlineScript(FormEnhancer.script)
            if hasFiles { InlineScript(FileFieldScript.script) }
        }
    }
}

extension Form: Sendable where Content: Sendable {}

extension Form where Content == DefaultFormContent<Input> {
    /// Every field in order, then a button.
    public init(_ action: Action<Input, Failure>, submit label: String) {
        self.action = action
        self.content = DefaultFormContent(submit: label)
    }
}

/// Every field of an input in order, then a submit button.
public struct DefaultFormContent<Input: FormInput>: HTML, Sendable {
    let submit: String

    public var body: some HTML {
        for field in Input.fields {
            FormFieldView(field: field)
        }
        SubmitButton(submit)
    }
}

/// The fields of an input, for a ``Form`` with its own arrangement.
public struct FormFields<Input: FormInput>: Sendable {
    /// The field's label, control and error message.
    public func field(_ key: PartialKeyPath<Input>) -> FormFieldView<Input> {
        FormFieldView(field: Input.fields.first { $0.key == key })
    }
}

/// A field's label and control, with its error when it has one.
public struct FormFieldView<Input: FormInput>: HTML, Sendable {
    let field: FormField<Input>?

    public var body: some HTML {
        if let field {
            let state = FormState.current
            let id = (state?.id ?? "form") + "-" + field.name
            let error = state?.error?.field == field.name ? state?.error?.message : nil
            let attributes = FieldAttributes(field: field, id: id, value: state?.values[field.name], hasError: error != nil)
            div(.custom(name: "data-sk-field", value: field.name)) {
                switch field.kind {
                case .text(let type):
                    label(.custom(name: "for", value: id)) { field.label }
                    Elementary.input(attributes: attributes.text(type))
                case .multiline:
                    label(.custom(name: "for", value: id)) { field.label }
                    textarea(attributes: attributes.multiline()) { state?.values[field.name] ?? "" }
                case .checkbox:
                    Elementary.input(attributes: attributes.checkbox())
                    label(.custom(name: "for", value: id)) { field.label }
                case .file:
                    label(.custom(name: "for", value: id)) { field.label }
                    Elementary.input(attributes: attributes.file())
                    p(.id(id + "-hint")) { field.fileHint }
                }
                if let error {
                    p(.id(id + "-error"), .custom(name: "role", value: "alert")) { error }
                }
            }
        } else {
            MissingField(input: "\(Input.self)")
        }
    }
}

private struct MissingField: HTML, Sendable {
    let input: String

    var body: some HTML {
        PageRendering.problem("a Form shows a field that \(input).fields does not list, so the action would never receive it")
        return EmptyHTML()
    }
}

private struct FieldAttributes<Input: FormInput> {
    let field: FormField<Input>
    let id: String
    let value: String?
    let hasError: Bool

    /// The attributes every control shares, by name; nil is a bare attribute.
    private var common: [(String, String?)] {
        var out: [(String, String?)] = [("id", id), ("name", field.name)]
        if field.required { out.append(("required", nil)) }
        if field.kind != .checkbox, field.kind != .file {
            if field.minLength > 0 { out.append(("minlength", String(field.minLength))) }
            out.append(("maxlength", String(field.maxLength)))
        }
        if let autocomplete = field.autocomplete { out.append(("autocomplete", autocomplete)) }
        if hasError { out += [("aria-invalid", "true"), ("aria-describedby", id + "-error" + (field.kind == .file ? " " + id + "-hint" : "")), ("autofocus", nil)] }
        return out
    }

    func text(_ type: String) -> [HTMLAttribute<HTMLTag.input>] {
        ([("type", type)] + common + (value.map { [("value", $0)] } ?? [])).map { .custom(name: $0.0, value: $0.1) }
    }

    func checkbox() -> [HTMLAttribute<HTMLTag.input>] {
        ([("type", "checkbox")] + common + (value == "on" ? [("checked", nil)] : [])).map { .custom(name: $0.0, value: $0.1) }
    }

    func file() -> [HTMLAttribute<HTMLTag.input>] {
        let accept = field.types.flatMap { [$0.mimeType] + $0.extensions.map { "." + $0 } }.joined(separator: ",")
        let hint: [(String, String?)] = hasError ? [] : [("aria-describedby", id + "-hint")]
        return ([("type", "file")] + common + hint + [
            ("accept", accept), ("data-sk-max", String(field.maxSize.bytes)), ("data-sk-big", FieldViolation.tooLarge(field.maxSize).message(label: field.label)),
        ]).map { .custom(name: $0.0, value: $0.1) }
    }

    func multiline() -> [HTMLAttribute<HTMLTag.textarea>] {
        common.map { .custom(name: $0.0, value: $0.1) }
    }
}

/// What one form shows for this request.
struct FormState: Sendable {
    @TaskLocal static var current: FormState?

    struct Problem: Sendable {
        let message: String
        let field: String?
    }

    let id: String
    var token = ""
    var error: Problem?
    var values: [String: String] = [:]
}

enum FormMarkup {
    static func id(_ action: String) -> String { "form-" + action }

    /// The visitor's session for a page, started or renewed once however many forms it has.
    private struct PageSession: Sendable {
        let session: Session
        let flash: ActionCookies.Flash?
    }

    /// Starts or renews the visitor's session, and takes the flash, once per page.
    private static func pageSession(_ settings: ActionsExtension, request: RequestInfo) -> (PageSession, Date) {
        PageRendering.preventCaching()
        let cookies = settings.cookies(stage: PageRendering.stage ?? .production)
        let now = settings.state.now()
        let page = PageRendering.shared(PageSession.self) {
            let known = cookies.session(in: request, now: now)
            var session = known ?? Session(now: now)
            if known == nil || cookies.isStale(session, now: now) {
                session.created = now
                if let sealed = cookies.sealed(session) {
                    PageRendering.addResponseHeader(cookies.setCookie(cookies.sessionName, sealed, maxAge: cookies.sessionLifetime))
                }
            }
            // One use: the values are shown once, unless this is only a prefetch.
            if request.cookie(cookies.flashName) != nil, request.header("sec-purpose")?.contains("prefetch") != true {
                PageRendering.addResponseHeader(cookies.setCookie(cookies.flashName, "", maxAge: 0))
            }
            return PageSession(session: session, flash: known.flatMap { cookies.flash(in: request, session: $0, now: now) })
        }
        return (page, now)
    }

    /// The token a script on this page sends with a JSON call to the action.
    static func apiToken(for action: String) -> String? {
        guard let request = PageRendering.request, let settings = PageRendering.siteExtension(ActionsExtension.self), let api = settings.api else { return nil }
        let (page, now) = pageSession(settings, request: request)
        return FormToken(action: action, path: api.path(of: action), session: page.session).make(issued: Int(now.timeIntervalSince1970), signer: settings.signer)
    }

    static func state<Input, Failure>(for action: Action<Input, Failure>) -> FormState {
        let id = id(action.name)
        var state = FormState(id: id)
        guard let request = PageRendering.request, let path = PageRendering.currentPath else {
            PageRendering.problem("Form(\(action.name)) is on a prerendered page, but its token is made for each visitor; make the page an OnDemandPage")
            return state
        }
        guard let settings = PageRendering.siteExtension(ActionsExtension.self), settings.actions.contains(where: { $0.name == action.name }) else {
            PageRendering.problem("Form(\(action.name)) posts to an action that site.actions does not list")
            return state
        }
        if PageRendering.uniqueID(id) != id {
            PageRendering.problem("the page has two forms for the action \(action.name); a page can have one of each")
        }
        let (page, now) = pageSession(settings, request: request)

        var issued = Int(now.timeIntervalSince1970)
        let query = RouteLocation(path: "/", query: request.query)?.query ?? [:]
        if let code = query["error"], query["form"] ?? action.name == action.name {
            state.error = problem(code, for: action)
            if state.error != nil, let flash = page.flash, flash.action == action.name, flash.path == path {
                state.values = flash.values
                // Correcting a mistake is quick, so the form keeps its first age, within reason.
                if issued - flash.issued < 3600 { issued = min(issued, flash.issued) }
            }
        }
        state.token = FormToken(action: action.name, path: path, session: page.session).make(issued: issued, signer: settings.signer)
        return state
    }

    /// The message for a code from the URL, if it is one the form can produce.
    static func problem<Input, Failure>(_ code: String, for action: Action<Input, Failure>) -> FormState.Problem? {
        if let failure = Failure(rawValue: code) { return FormState.Problem(message: failure.message, field: failure.field) }
        if let message = Refusal.messages[code] { return FormState.Problem(message: message, field: nil) }
        let parts = code.split(separator: ".").map(String.init)
        guard parts.count == 2, let field = Input.fields.first(where: { $0.name == parts[0] }) else { return nil }
        let violations: [FieldViolation] = [.missing, .tooShort(field.minLength), .tooLong(field.maxLength), .malformed]
        return (field.kind == .file ? field.possibleViolations : violations).first { $0.code == parts[1] }.map { FormState.Problem(message: $0.message(label: field.label), field: field.name) }
    }
}

extension PageRendering {
    fileprivate static func addResponseHeader(_ header: (String, String)) {
        addResponseHeader(header.0, header.1)
    }
}
