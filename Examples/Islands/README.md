# Islands demo (phase 5, first slice)

One page with one `client:visible` island: a counter written in Embedded Swift.

```bash
Client/build.sh
```

```bash
swift run IslandsDemo build
```

Then, from the repository root, `swift run skerry preview --dist Examples/Islands/dist`.

Needs the Swift 6.4.1 toolchain from swift.org, its Embedded Wasm SDK and `wasm-opt`.

## Sizes (brotli -q 11, 2026-12-31, Swift 6.4.1, JavaScriptKit 0.59.0)

| What | Bytes |
| --- | ---: |
| `App.wasm` | 20,442 |
| Loader with `runtime.js`, not minified | 7,553 |
| **Skerry island** | **27,995** |
| The same counter in plain JavaScript | 133 |
| The same counter in Preact 11.3.0 | 4,738 |

`Gate/run.py` prints these, and times each mount and its Long Animation Frames on AC power:

```bash
cd Gate && pnpm install && ./run.py
```

Mount time is not measured yet, so the phase 5 gate is **not met**.

## Deviations from DESIGN.md

- The island element is a `div`, not a custom element.
- Mount exports take no arguments: the element is `globalThis.skerryIsland`.
- Props are `data-` attributes read by hand; the build plugin generates no decoders yet.
- No manifest, preload, `media` trigger, `WebAssembly.validate` check, tiers or per-island report.
- The CSP gets `'self'` and `'wasm-unsafe-eval'` for the whole site, not only pages with islands,
  and setting `site.security` after `site.islands` drops them.
- `skerry build` and `skerry dev` do not build the module; `Client/build.sh` does.
- The loader stubs the module's BridgeJS (`bjs`) imports with functions that do nothing.
