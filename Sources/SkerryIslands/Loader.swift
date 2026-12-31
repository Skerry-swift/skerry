/// The loader, appended to JavaScriptKit's `runtime.js` to make one module script. It mounts
/// each island when its trigger fires, fetching and starting the Wasm module only then.
///
/// A mount export takes no arguments: it reads its element from `globalThis.skerryIsland`,
/// which is set just before the call, and the module runs nothing in between.
enum Loader {
    static func source(wasm: String, integrity: String) -> String {
        """
        (()=>{
        if(!globalThis.WebAssembly)return;
        let module;
        const start=()=>module??=(async()=>{
        const swift=new SwiftRuntime();
        let memory;
        const {instance}=await WebAssembly.instantiateStreaming(fetch("\(wasm)",{integrity:"\(integrity)"}),{
        javascript_kit:swift.wasmImports,
        bjs:new Proxy({},{get:()=>()=>{}}),
        wasi_snapshot_preview1:{random_get:(p,n)=>{crypto.getRandomValues(new Uint8Array(memory.buffer,p,n));return 0}}});
        memory=instance.exports.memory;
        swift.setInstance(instance);
        instance.exports._initialize();
        swift.main();
        return instance.exports
        })();
        const mount=async e=>{
        const exports=await start();
        globalThis.skerryIsland=e;
        exports["island_"+e.dataset.skIsland+"_mount"]();
        e.dataset.skMounted=""
        };
        for(const e of document.querySelectorAll("[data-sk-island]")){
        const on=e.dataset.skOn;
        if(on=="load")mount(e);
        else if(on=="idle")(globalThis.requestIdleCallback??setTimeout)(()=>mount(e));
        else new IntersectionObserver((entries,o)=>{if(entries.some(x=>x.isIntersecting)){o.disconnect();mount(e)}}).observe(e)
        }
        })();
        """
    }
}
