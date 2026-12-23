import Elementary

/// An inline script the framework itself writes into a page, such as the form enhancer. The
/// page's `script-src` lists its hash, so it is the only kind of script the page can run.
public struct PageScript: Sendable, Hashable {
    /// Names the script in size reports and budget errors.
    public let name: String
    public let source: String
    /// `sha256-…`, for the Content-Security-Policy.
    public let hash: String

    package init(name: String, source: String) {
        precondition(!source.lowercased().contains("</script") && !source.contains("<!--"), "\(name) would close its own script element")
        self.name = name
        self.source = source
        self.hash = "sha256-" + SHA256.base64(Array(source.utf8))
    }
}

/// Writes a ``PageScript`` once per page, however many components ask for it.
package struct InlineScript: HTML, Sendable {
    let script: PageScript

    package init(_ script: PageScript) {
        self.script = script
    }

    package var body: some HTML {
        if RenderContext.current?.addScript(script) ?? true {
            HTMLRaw("<script>" + script.source + "</script>")
        }
    }
}
