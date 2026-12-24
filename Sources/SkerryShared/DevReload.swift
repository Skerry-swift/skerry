#if !hasFeature(Embedded)
/// The script `skerry dev` adds to pages as it serves them, so the browser follows each
/// save. It is never part of a build: the servers add it to the response, and allow it by
/// hash in that response's Content-Security-Policy.
///
/// It listens to an event stream the tool serves on a port of its own. `reload` loads the
/// page again; `styles` swaps the stylesheets whose address changed and leaves the rest of
/// the page, such as a half-filled form, alone.
package struct DevReload: Sendable {
    /// Holds the event stream's port in the environment of a site that serves itself.
    package static let portVariable = "SKERRY_DEV_RELOAD_PORT"
    /// Holds the package's target folders by target name, as JSON, in a site's environment.
    package static let sourcesVariable = "SKERRY_DEV_SOURCES"

    package let port: Int
    package let script: String
    private let hash: String

    package init(port: Int) {
        self.port = port
        script = """
            (()=>{let lost=false;const events=new EventSource("http://"+location.hostname+":\(port)/");\
            events.onerror=()=>{lost=true};events.onopen=()=>{if(lost)location.reload()};\
            events.addEventListener("reload",()=>location.reload());\
            events.addEventListener("styles",async()=>{try{\
            const page=new DOMParser().parseFromString(await(await fetch(location.href)).text(),"text/html");\
            const now=[...document.querySelectorAll('link[rel="stylesheet"]')],next=[...page.querySelectorAll('link[rel="stylesheet"]')];\
            if(now.length!==next.length)return location.reload();\
            now.forEach((old,i)=>{if(old.getAttribute("href")===next[i].getAttribute("href"))return;\
            const link=document.importNode(next[i]);link.onload=()=>old.remove();link.onerror=()=>location.reload();old.after(link)})\
            }catch{location.reload()}})})()
            """
        hash = "'sha256-" + SHA256.base64(Array(script.utf8)) + "'"
    }

    /// The page with the script at the end of its body. A page that carries its policy in a
    /// `<meta>` tag gets that one changed too.
    package func addingScript(to page: [UInt8]) -> [UInt8] {
        var page = page
        guard let end = Self.lastIndex(of: "</body>", in: page) else { return page }
        page.insert(contentsOf: Array("<script>\(script)</script>".utf8), at: end)
        if let tag = Self.index(of: #"http-equiv="Content-Security-Policy""#, in: page, from: 0),
           let content = Self.index(of: #"content=""#, in: page, from: tag) {
            let start = content + #"content=""#.utf8.count
            if let quote = page[start...].firstIndex(of: UInt8(ascii: "\"")) {
                let policy = allowingScript(in: String(decoding: page[start..<quote], as: UTF8.self))
                page.replaceSubrange(start..<quote, with: Array(policy.utf8))
            }
        }
        return page
    }

    /// A Content-Security-Policy value that also allows the script and its event stream.
    package func allowingScript(in policy: String) -> String {
        // Any host name on that port: the page's own is `localhost`, an address or a name.
        let stream = "http://*:\(port)"
        var sawScripts = false, sawConnections = false
        var directives = policy.split(separator: ";").map { directive -> String in
            var words = directive.split(separator: " ").map(String.init)
            switch words.first {
            case "script-src":
                sawScripts = true
                words.removeAll { $0 == "'none'" }
                words.append(hash)
            case "connect-src":
                sawConnections = true
                words.removeAll { $0 == "'none'" }
                words += ["'self'", stream].filter { !words.contains($0) }
            default: break
            }
            return words.joined(separator: " ")
        }
        if !sawScripts { directives.append("script-src 'self' \(hash)") }
        if !sawConnections { directives.append("connect-src 'self' \(stream)") }
        return directives.joined(separator: "; ")
    }

    /// Changes a response as the servers send it. Only HTML pages change, and they are not
    /// kept by the browser: a copy from an earlier `dev` would listen to a closed port.
    package func apply(headers: inout [(String, String)], body: inout [UInt8]) {
        guard headers.contains(where: { $0.0.lowercased() == "content-type" && $0.1.hasPrefix("text/html") }) else { return }
        body = addingScript(to: body)
        headers.removeAll { ["etag", "last-modified", "cache-control"].contains($0.0.lowercased()) }
        headers.append(("Cache-Control", "no-store"))
        headers = headers.map { $0.0.lowercased().hasPrefix("content-security-policy") ? ($0.0, allowingScript(in: $0.1)) : $0 }
    }

    /// Request headers that could turn a page into a 304, which can't carry the script.
    package static func isConditional(_ header: String) -> Bool {
        ["if-none-match", "if-modified-since"].contains(header.lowercased())
    }

    private static func index(of text: String, in bytes: [UInt8], from start: Int) -> Int? {
        let text = Array(text.utf8)
        guard bytes.count - start >= text.count else { return nil }
        return (start...bytes.count - text.count).first { bytes[$0] == text[0] && bytes[$0..<$0 + text.count].elementsEqual(text) }
    }

    private static func lastIndex(of text: String, in bytes: [UInt8]) -> Int? {
        let text = Array(text.utf8)
        guard bytes.count >= text.count else { return nil }
        return (0...bytes.count - text.count).last { bytes[$0] == text[0] && bytes[$0..<$0 + text.count].elementsEqual(text) }
    }
}
#endif
