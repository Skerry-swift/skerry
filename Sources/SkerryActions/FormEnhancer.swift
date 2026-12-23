import Skerry

/// The one script a page with a form runs. It posts the form with `fetch` and an
/// `X-Enhanced` header, then goes to the page the answer names, or swaps in the form the
/// answer holds and focuses its error. When the request itself fails, it sends the form the
/// ordinary way. It listens on the document, so a swapped-in form needs nothing new.
///
/// The answer is parsed with `DOMParser`, which never runs scripts, and it only ever comes
/// from the site itself.
enum FormEnhancer {
    static let script = PageScript(name: "form enhancer", source: source)

    static let source = """
    addEventListener("submit",async e=>{\
    const f=e.target,a=f.getAttribute("data-sk-form");\
    if(!a||e.defaultPrevented)return;\
    e.preventDefault();\
    if(f.getAttribute("aria-busy"))return;\
    f.setAttribute("aria-busy","true");\
    try{\
    const b=new FormData(f),\
    r=await fetch(f.getAttribute("action"),{method:"POST",body:f.enctype[0]=="m"?b:new URLSearchParams(b),headers:{"X-Enhanced":"1"}}),\
    l=r.headers.get("X-Location");\
    if(l)return location.assign(l);\
    const d=new DOMParser().parseFromString(await r.text(),"text/html"),n=d.querySelector("form");\
    if(r.headers.get("X-Form")!==a)return document.body.replaceWith(document.adoptNode(d.body));\
    f.replaceWith(document.adoptNode(n));\
    n.querySelector("[autofocus]")?.focus()\
    }catch{HTMLFormElement.prototype.submit.call(f)}\
    });\
    addEventListener("pageshow",()=>document.querySelectorAll("form[data-sk-form][aria-busy]").forEach(f=>f.removeAttribute("aria-busy")))
    """
}
