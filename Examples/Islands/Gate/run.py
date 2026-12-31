#!/usr/bin/env python3
"""The phase 5 gate: what one counter weighs, and how long it takes to mount, as a Skerry
island, in plain JavaScript and in Preact.

    ../Client/build.sh && (cd .. && swift run IslandsDemo build) && pnpm install && ./run.py

Sizes are `brotli -q 11`. Each timed run is a new headless Chrome with an empty profile, and
measures from adding the script to the button appearing, over localhost, so it is compile and
run time rather than network time. Times only on AC power.
"""
import http.server, json, pathlib, shutil, statistics, subprocess, sys, tempfile, threading, urllib.parse

HERE = pathlib.Path(__file__).resolve().parent
DIST = HERE.parent / "dist"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
RUNS = 30

loader = next(DIST.glob("_skerry/islands.*.js"))
wasm = next(DIST.glob("_skerry/islands.*.wasm"))
preact = HERE / "node_modules/preact/dist/preact.mjs"

def brotli(path):
    return len(subprocess.run(["brotli", "-q", "11", "-c", path], check=True, capture_output=True).stdout)

VARIANTS = {
    "skerry": ('data-sk-island="counter" data-sk-on="load"', f"/_skerry/{loader.name}", [loader, wasm]),
    "plain": ("data-counter", "/plain.js", [HERE / "plain.js"]),
    "preact": ("data-counter", "/preact-counter.js", [preact, HERE / "preact-counter.js"]),
}

PAGE = """<!doctype html><meta charset="utf-8"><div ATTRS data-start="3"><p>Count: 3</p></div>
<script>
const frames = [];
new PerformanceObserver(l => frames.push(...l.getEntries().map(e => e.duration)))
  .observe({type: "long-animation-frame", buffered: true});
const host = document.querySelector("[data-start]");
new MutationObserver((_, observer) => {
  const button = host.querySelector("button");
  if (!button) return;
  const ms = performance.now() - start;
  observer.disconnect();
  button.click();
  // Long Animation Frames are reported after the frame ends.
  setTimeout(() => fetch("/result?" + new URLSearchParams({
    ms, clicked: button.textContent, frames: JSON.stringify(frames)})), 200);
}).observe(host, {childList: true});
const script = document.createElement("script");
script.type = "module";
script.src = "SRC";
const start = performance.now();
document.body.append(script);
</script>"""

result, done = {}, threading.Event()

class Handler(http.server.SimpleHTTPRequestHandler):
    extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
                      ".mjs": "text/javascript", ".js": "text/javascript", ".wasm": "application/wasm"}

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        if url.path != "/result":
            return super().do_GET()
        result.update(urllib.parse.parse_qsl(url.query))
        self.send_response(204)
        self.end_headers()
        done.set()

    def log_message(self, *args):
        pass

def measure(url):
    done.clear()
    result.clear()
    with tempfile.TemporaryDirectory() as profile:
        chrome = subprocess.Popen(
            [CHROME, "--headless=new", "--no-first-run", f"--user-data-dir={profile}", url],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            if not done.wait(30):
                sys.exit(f"{url} never reported: did it mount?")
        finally:
            chrome.terminate()
            chrome.wait()
    if result["clicked"] != "Count: 4":
        sys.exit(f"{url}: the button says {result['clicked']!r} after a click")
    return float(result["ms"]), json.loads(result["frames"])

def main():
    print("Sizes, bytes of brotli -q 11:")
    for name, (_, _, files) in VARIANTS.items():
        sizes = [brotli(f) for f in files]
        print(f"  {name:7} {sum(sizes):6}   ({' + '.join(f'{f.name} {s}' for f, s in zip(files, sizes))})")

    on_battery = "AC Power" not in subprocess.run(["pmset", "-g", "batt"], capture_output=True, text=True).stdout
    smoke = "--smoke" in sys.argv
    if on_battery and not smoke:
        sys.exit("\nNot timed: on battery. Connect power and run again.")

    with tempfile.TemporaryDirectory() as root:
        root = pathlib.Path(root)
        shutil.copytree(DIST / "_skerry", root / "_skerry")
        for f in (HERE / "plain.js", HERE / "preact-counter.js", preact):
            shutil.copy(f, root)
        for name, (attrs, src, _) in VARIANTS.items():
            (root / f"{name}.html").write_text(PAGE.replace("ATTRS", attrs).replace("SRC", src))
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), lambda *a: Handler(*a, directory=str(root)))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f"http://127.0.0.1:{server.server_port}"

        times, long_frames = {n: [] for n in VARIANTS}, {n: [] for n in VARIANTS}
        # Interleaved, so that anything else the machine does lands on all three.
        for _ in range(1 if smoke else RUNS):
            for name in VARIANTS:
                ms, frames = measure(f"{base}/{name}.html")
                times[name].append(ms)
                long_frames[name] += frames
        server.shutdown()

    if smoke:
        print("\nSmoke run: all three mounted and counted a click. Times not reported.")
        return
    print(f"\nMount time in ms over {RUNS} cold runs:")
    for name, ms in times.items():
        ms.sort()
        worst = max(long_frames[name], default=0)
        print(f"  {name:7} median {statistics.median(ms):6.1f}   p90 {ms[int(len(ms) * 0.9) - 1]:6.1f}"
              f"   long animation frames {len(long_frames[name])}, longest {worst:.0f}")

main()
