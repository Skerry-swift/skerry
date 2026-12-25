import Skerry
import SkerryContent

/// Swift code with its file's name above it.
struct CodeBlock: HTML {
    let label: String
    let source: String

    var body: some HTML {
        figure(.class("code")) {
            figcaption { label }
            HighlightedCode(source, language: "swift")
        }
    }
}
