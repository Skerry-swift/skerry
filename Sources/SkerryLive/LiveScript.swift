import Skerry

/// The script a page with a `Live` runs. It listens to the page's stream and swaps in the
/// parts that changed, by id. An event carries the content's version as its id, so a part the
/// page already shows is left alone; its data is the page's layout stylesheet on the first
/// line, loaded first when the page does not have it yet, then the HTML.
///
/// Only a page someone is looking at listens: a hidden tab, one in the back/forward cache and
/// a speculatively loaded one hold no connection, and get what they missed when they are shown.
///
/// `setHTML()` drops scripts and event handlers whatever the HTML says. The content comes from
/// the site itself, escaped like any page, so browsers without it use `innerHTML`.
enum LiveScript {
    static let script = PageScript(name: "live updates", source: source)

    static let source = """
    (()=>{\
    let s,t;\
    const d=document,\
    show=e=>{\
    const r=d.getElementById(e.type);\
    if(!r)return;\
    r.skE=e;\
    if(r.dataset.skV===e.lastEventId)return;\
    const i=e.data.indexOf("\\n"),c=e.data.slice(0,i),\
    swap=()=>{\
    if(r.skE!==e)return;\
    const h=e.data.slice(i+1),a=d.activeElement,l=a&&a.getAttribute("href"),\
    k=r.contains(a)&&(a.id?"#"+CSS.escape(a.id):l&&'[href="'+CSS.escape(l)+'"]');\
    r.setHTML?r.setHTML(h,{sanitizer:{}}):r.innerHTML=h;\
    r.dataset.skV=e.lastEventId;\
    k&&r.querySelector(k)?.focus()\
    },\
    f=[...d.querySelectorAll("link[rel=stylesheet]")];\
    if(!c||f.some(l=>l.getAttribute("href")===c))return swap();\
    const n=d.createElement("link");\
    n.rel="stylesheet";n.href=c;n.onload=n.onerror=swap;\
    f[0]?f[0].before(n):d.head.append(n)\
    },\
    close=()=>{clearTimeout(t);s&&s.close();s=0},\
    open=()=>{\
    const r=d.querySelectorAll("[data-sk-live]");\
    if(s||d.hidden||d.prerendering||!r[0])return;\
    clearTimeout(t);\
    s=new EventSource(r[0].dataset.skLive);\
    r.forEach(e=>s.addEventListener(e.id,show));\
    s.onerror=()=>{if(s&&s.readyState==2){close();t=setTimeout(open,3e4)}}\
    };\
    d.addEventListener("DOMContentLoaded",open);\
    d.addEventListener("prerenderingchange",open);\
    d.addEventListener("visibilitychange",()=>d.hidden?close():open());\
    addEventListener("pagehide",close);\
    addEventListener("pageshow",open)\
    })()
    """
}
