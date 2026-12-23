import Skerry

/// On pages with a file field: says a file is too big when it is chosen, instead of after it
/// was sent. The browser then shows the message and holds the form back.
enum FileFieldScript {
    static let script = PageScript(name: "file size check", source: source)

    static let source = """
    addEventListener("change",({target:t})=>{\
    const m=t.dataset?.skMax;\
    if(m&&t.files)t.setCustomValidity([...t.files].some(f=>f.size>m)?t.dataset.skBig:""),t.reportValidity()\
    })
    """
}
