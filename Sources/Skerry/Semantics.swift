import Elementary

// Semantic elements whose names and relationships are arguments, so they cannot be left out
// or left dangling (DESIGN.md, HTML element tiers and Generated ARIA).

// MARK: - Landmarks

/// A `<section>` named by its own heading, which makes it a landmark that screen readers list.
/// The heading's level follows from nesting, as for ``Heading``.
///
///     Region("Latest posts") { PostList(posts: posts) }
public struct Region<Content: HTML>: HTML {
    let title: String
    let content: Content

    public init(_ title: String, @HTMLBuilder content: () -> Content) {
        precondition(!title.trimmingCharacters(in: .whitespaces).isEmpty, "Region needs a title")
        self.title = title
        self.content = content()
    }

    public var body: some HTML {
        let id = PageRendering.uniqueID("region-" + slug(title))
        Section(.custom(name: "aria-labelledby", value: id)) {
            Heading(title, id: Fragment(id))
            content
        }
    }
}

extension Region: Sendable where Content: Sendable {}

private func slug(_ text: String) -> String {
    let parts = text.lowercased().split { !$0.isLetter && !$0.isNumber }
    let joined = parts.joined(separator: "-")
    return Fragment.isValidID(joined) ? joined : "section"
}

public enum SearchTag: HTMLTrait.Paired {
    public static let name = "search"
}

/// The `<search>` landmark, around a ``GetForm`` or whatever else finds things on the site.
public struct Search<Content: HTML>: HTML {
    let content: Content

    public init(@HTMLBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some HTML<SearchTag> {
        HTMLElement<SearchTag, Content> { content }
    }
}

extension Search: Sendable where Content: Sendable {}

// MARK: - Tables

/// A `<table>` with a required caption, which names it. Mark its header cells with
/// ``ColumnHeader`` and ``RowHeader``, so a screen reader can say which headers a cell is under.
///
///     Table(caption: "Prices") {
///         thead { tr { ColumnHeader("Plan"); ColumnHeader("Price") } }
///         tbody { tr { RowHeader("Free"); td { "0" } } }
///     }
public struct Table<Content: HTML>: HTML {
    let title: String
    let content: Content

    public init(caption: String, @HTMLBuilder content: () -> Content) {
        precondition(!caption.trimmingCharacters(in: .whitespaces).isEmpty, "Table needs a caption")
        self.title = caption
        self.content = content()
    }

    public var body: some HTML<HTMLTag.table> {
        Elementary.table {
            Elementary.caption { title }
            content
        }
    }
}

extension Table: Sendable where Content: Sendable {}

/// `<th scope="col">`.
public struct ColumnHeader<Content: HTML>: HTML {
    let content: Content

    public init(@HTMLBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some HTML<HTMLTag.th> {
        Elementary.th(.custom(name: "scope", value: "col")) { content }
    }
}

/// `<th scope="row">`.
public struct RowHeader<Content: HTML>: HTML {
    let content: Content

    public init(@HTMLBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some HTML<HTMLTag.th> {
        Elementary.th(.custom(name: "scope", value: "row")) { content }
    }
}

extension ColumnHeader: Sendable where Content: Sendable {}
extension RowHeader: Sendable where Content: Sendable {}

public extension ColumnHeader where Content == HTMLText {
    init(_ text: String) {
        self.init { HTMLText(text) }
    }
}

public extension RowHeader where Content == HTMLText {
    init(_ text: String) {
        self.init { HTMLText(text) }
    }
}

// MARK: - Dialogs

/// What closes a ``Dialog`` besides its own button (`closedby`). Browsers without support
/// close it on Esc.
public enum DialogDismissal: String, Sendable {
    /// A click outside it, or Esc.
    case lightDismiss = "any"
    /// Esc and other platform close actions.
    case closeRequest = "closerequest"
    /// Only a button.
    case button = "none"
}

/// A modal `<dialog>` with a title that names it and a button that closes it, opened by a
/// ``DialogButton`` with the same id. No script: the buttons use `commandfor`, so in a browser
/// without it the dialog does not open, and nothing the page needs may be only inside one.
public struct Dialog<Content: HTML>: HTML {
    let id: Fragment
    let title: String
    let dismissal: DialogDismissal
    let closeLabel: String
    let content: Content

    public init(_ id: Fragment, title: String, dismissal: DialogDismissal = .closeRequest, closeLabel: String = "Close", @HTMLBuilder content: () -> Content) {
        precondition(!title.trimmingCharacters(in: .whitespaces).isEmpty, "Dialog needs a title")
        self.id = id
        self.title = title
        self.dismissal = dismissal
        self.closeLabel = closeLabel
        self.content = content()
    }

    public var body: some HTML<HTMLTag.dialog> {
        let titleID = id.id + "-title"
        Elementary.dialog(
            .id(id.id), .custom(name: "closedby", value: dismissal.rawValue), .custom(name: "aria-labelledby", value: titleID)
        ) {
            // A dialog stands apart from the page's outline, one level below its top heading.
            Elementary.h2(.id(titleID)) { title }
            content
            Elementary.button(.type(.button), .custom(name: "commandfor", value: id.id), .custom(name: "command", value: "close")) {
                closeLabel
            }
        }
    }
}

extension Dialog: Sendable where Content: Sendable {}

/// A button that opens the ``Dialog`` with the same id as a modal.
public struct DialogButton<Content: HTML>: HTML {
    let id: Fragment
    let content: Content

    public init(opens id: Fragment, @HTMLBuilder content: () -> Content) {
        self.id = id
        self.content = content()
    }

    public var body: some HTML<HTMLTag.button> {
        Elementary.button(.type(.button), .custom(name: "commandfor", value: id.id), .custom(name: "command", value: "show-modal")) {
            content
        }
    }
}

extension DialogButton: Sendable where Content: Sendable {}

// MARK: - Popovers

/// A panel that floats above the page without blocking it, opened by a ``PopoverButton`` with
/// the same id. It closes on Esc, on a click outside it and with its own button, all without
/// script. Use ``Dialog`` when the reader must answer before going on.
public struct Popover<Content: HTML>: HTML {
    let id: Fragment
    let title: String
    let closeLabel: String
    let content: Content

    public init(_ id: Fragment, title: String, closeLabel: String = "Close", @HTMLBuilder content: () -> Content) {
        precondition(!title.trimmingCharacters(in: .whitespaces).isEmpty, "Popover needs a title")
        self.id = id
        self.title = title
        self.closeLabel = closeLabel
        self.content = content()
    }

    public var body: some HTML<HTMLTag.div> {
        let titleID = id.id + "-title"
        Elementary.div(
            .id(id.id), .custom(name: "popover", value: "auto"), .custom(name: "role", value: "dialog"),
            .custom(name: "aria-labelledby", value: titleID)
        ) {
            Elementary.h2(.id(titleID)) { title }
            content
            Elementary.button(.type(.button), .custom(name: "popovertarget", value: id.id), .custom(name: "popovertargetaction", value: "hide")) {
                closeLabel
            }
        }
    }
}

extension Popover: Sendable where Content: Sendable {}

/// A button that shows and hides the ``Popover`` with the same id.
public struct PopoverButton<Content: HTML>: HTML {
    let id: Fragment
    let content: Content

    public init(opens id: Fragment, @HTMLBuilder content: () -> Content) {
        self.id = id
        self.content = content()
    }

    public var body: some HTML<HTMLTag.button> {
        Elementary.button(.type(.button), .custom(name: "popovertarget", value: id.id)) { content }
    }
}

extension PopoverButton: Sendable where Content: Sendable {}
