# Benchmark re-run after the build-performance fixes

Re-run on 2026-10-19 on the same machine, corpus and Astro configurations as [RESULTS.md](RESULTS.md), against the current `swift-astro/` package with the six fixes from "swift-astro gaps". Each configuration ran 5 times; the tables give the median and the range (min–max). All 90 measured runs plus the 30-row warm re-run were on AC power (logged per row in `results-after-fixes/raw.csv`).

**Short version.**
- **The crash is gone.** The real package builds all 5,002 pages, with no patches.
- **Cold builds:** the cold compile is 3.2× faster (57.4 → 17.7 s), because static sites no longer compile the server stack. A full site build from an empty `dist/` now ties Astro: 4.22 s against 4.20 s, with brotli budgets included.
- **Warm builds** now favour swift-astro: 2.49 s in total against Astro's 5.15 s. The swift-astro site build itself takes 0.58 s.
- **Cold totals** still favour Astro, about 5× at 5,000 pages and about 26× at 50, because of compiling. The gap was about 30× and 120×.
- **Memory:** about 90 MB against Astro's 2.1 GB.

## Results

### 5,000 posts

"Total" for swift-astro is `swift build -c release` plus running the site binary; resolution is listed separately and not included. Before-fix numbers are from RESULTS.md. Its "as built" column could only run with `patched/` (the real package crashed), and its best warm column also needed the two benchmark patches.

| Measurement | Astro 7.4 (parity) | Astro 7.4 (defaults: Shiki) | swift-astro before (RESULTS.md, patched, brotli -q 11) | swift-astro after fixes | swift-astro after fixes, budgets off |
| --- | --- | --- | --- | --- | --- |
| Cold build, total (s) | **4.20** (4.16–6.05) | 7.09 (6.86–7.93) | 116 (101–123) | 21.9 (21.4–22.3) | – |
| └ resolve (s, not in total) | – | – | 8.93 (6.82–9.45) | 6.89 (6.74–18.0) | – |
| └ compile (s) | – | – | 57.4 (48.7–65.8) | **17.7** (17.4–18.0) | – |
| └ site build (s) | 4.20 | 7.09 | 56.4 (49.5–59.0) | **4.22** (3.99–4.31) | – |
| Warm build, total (s) | 5.15 (4.45–6.42) | 5.33 (4.90–7.40) | 56.3 (53.9–103); best patched 10.7 | **2.49** (2.48–7.04) | 2.38 (2.25–2.65) |
| └ no-op `swift build` (s) | – | – | 3.19 (2.35–4.19) | 1.93 (1.88–6.44) | 1.84 (1.74–2.09) |
| └ site build (s) | 5.15 | 5.33 | 53.1 (51.0–98.4); best patched 5.01 | **0.58** (0.54–0.60) | 0.54 (0.51–0.67) |
| Peak RSS, site build (MB) | 2169 cold / 2130 warm | 3257 cold / 2446 warm | 153 | **93** cold / **89** warm | 88 warm |
| Peak RSS, compiler (MB, largest process) | – | – | 1154 cold; 290 warm | **552** cold; 182 warm | 182 warm |
| Pages (HTML files) | 5,002 | 5,002 | 5,002 | 5,003 (adds `500.html`) | same |
| Output (`dist`) | 53.9 MB / 5,006 files | – | 54.9 MB / 5,009 | 56.5 MB / 5,010 | same |

Budget measurement in the "after" columns is the new default, `brotli -q 5`, which the build labels as an estimate. On this corpus it was about 9% larger than `-q 11`, and `-q 11` took 12.4 s of a 17 s cold build in a smoke test. `Budgets(measurement: .exact)` restores `-q 11`. It was not benchmarked; expect a cold site build near the 17 s smoke-test figure. The column has no cold budgets-off number: `bench.sh` has no cold budgets-off configuration. A smoke run, with tests running alongside, took 1.9 s.

**What "warm" means now.** A warm swift-astro build still loads all 5,000 posts and renders every page. It then:
- skips writing files whose ETag has not changed;
- reuses the brotli sizes cached in the page index;
- leaves `dist/` in place instead of deleting it.

Astro's warm build redoes its full output. The like-for-like comparison of rendering work is therefore the cold site build: 4.22 s against 4.20 s.

### 50 posts

| Measurement | Astro 7.4 (parity) | swift-astro before | swift-astro after fixes |
| --- | --- | --- | --- |
| Cold build, total (s) | **0.79** (0.67–0.91) | 113 (44–155) | 20.7 (18.0–23.1) |
| └ compile (s) | – | 112 (43–154) | 20.6 (17.9–23.0) |
| └ site build (s) | 0.79 | 0.97 (0.68–1.76) | **0.12** (0.11–0.12) |
| Warm build, total (s) | 0.80 (0.72–0.88) | 4.97 (2.74–5.86) | 2.28 (2.10–2.74) |
| └ no-op `swift build` (s) | – | 4.35 (2.29–4.52) | 2.27 (2.09–2.72) |
| └ site build (s) | 0.80 | 0.62 (0.44–1.34) | **0.01** (0.01–0.02) |
| Peak RSS, site build (MB) | 404 cold / 379 warm | 17 | 17 |

### Output equivalence

`compare_outputs.py` against Astro's parity build gives the same result as before.
- **Structure:** all 5,002 pages have identical structure, after the same normalizations: heading ids, SRI on the stylesheet, and hashed asset names.
- **Byte-identical:** `sitemap.xml` and `robots.txt`.
- **Files only swift-astro writes:** `.swift-astro-build`, `_headers` and `_redirects`, plus the new `500.html`. The page index is larger than before, because it now records the files the build owns and the cached budget sizes; that accounts for most of the extra 1.6 MB.

## Against DESIGN.md's Performance expectations

| Scenario (DESIGN.md) | Expectation | After the fixes | Verdict |
| --- | --- | --- | --- |
| Rendering 10k+ static pages, warm build | Swift likely faster | At 5,000 pages, 2.49 s in total against 5.15 s. That includes a 1.9 s no-op `swift build`; the site build itself is 0.58 s. With nothing cached (empty `dist/`), the site build ties Astro: 4.22 s against 4.20 s. | **Confirmed for unchanged rebuilds**, mostly because swift-astro now skips unchanged writes and measurements. Rendering itself ties Astro, not faster. |
| Small site, cold build | Astro likely faster or comparable | 50 pages: 0.79 s against 20.7 s | **Confirmed.** About 26× (it was 120×). The remaining cost is compiling Elementary, SwiftAstro and the site. |
| Peak memory | – | 89–93 MB against 2.1–3.3 GB at 5,000 pages | swift-astro uses about 23× less memory. The compiler's largest process halved (1,154 → 552 MB). |

## What changed in swift-astro

Each fix is in `swift-astro/README.md` ("Build performance") with its tests.

1. **Crash:** brotli runs in batches of 500 files.
2. **Budget cost:** budgets measure with `brotli -q 5` by default and label the numbers as an estimate; `-q 11` is opt-in.
   - routes with `.off` budgets are skipped;
   - sizes are cached in the page index by ETag and method, and kept even through a budgets-off build;
   - batches run in parallel.
3. **Quadratic lookup:** routes are looked up by path in a dictionary, and each path is computed once.
4. **Date formatting:** ISO and HTTP dates are formatted by hand; the display formatter is cached per language.
5. **Pipeline:**
   - pages render on every core, in route order for the output;
   - each page is written as it renders, without atomic renames;
   - unchanged files are skipped and stale ones removed;
   - `dist/` is not deleted;
   - a failed build marks the page index incomplete.
6. **Server split:** Hummingbird lives in a new `SwiftAstroServer` product. The benchmark site depends only on `SwiftAstro` and compiles no NIO, Hummingbird, swift-crypto or certificate modules; its `.build-fixed.noindex/release/Modules` holds none.

## Changes to the benchmark

- **`bench.sh`:**
  - with `SWIFT_ASTRO_PATH` set, the Swift configurations use that checkout (`swift-fixed`, `swift-fixed-budgets-off`, `swift-fixed-50`), and rows go to `results-after-fixes/raw.csv`;
  - every row now records the power source (`ac` or `battery`), and the script warns on battery;
  - without `SWIFT_ASTRO_PATH` it behaves as before.
- **`swift-site/Sources/BlogSite/main.swift`:** `BLOG_BUDGETS=off` sets `Budgets(default: Budget(severity: .off))`. No other site code changed; the benchmark site compiled against the new package unchanged, including the typed `ul`/`li`.

## Noise and caveats

- **Load average** at run start was 5–9 (one-minute). The main load was a busy `appstoreagent` (about one core), the Claude app and editor, and other Claude Code sessions. Docker Desktop was quit before the run, unlike the original run, where its VM used about one core.
- **The first warm pass had a bug, since fixed.** In it, `swift-fixed` warm runs followed `swift-fixed-budgets-off` runs on the same `dist/`, and a budgets-off build dropped the cached sizes from the page index. Each `swift-fixed` warm build therefore re-measured all pages (median 3.81 s against 0.66 s straight after priming).
  - I fixed the package to keep cached sizes through budgets-off builds, with a test (`aBudgetsOffBuildKeepsTheCache`), then re-ran the warm step for every configuration, Astro included.
  - The superseded rows are kept in `results-after-fixes/warm-before-cache-fix.csv`. The cold and 50-post rows did not depend on this and were not re-run.
- **The single outlier warm totals** (7.04 s swift-fixed, 7.40 s Astro defaults) come from a slow no-op `swift build` or a load spike; use the medians.
- **Not measured:** 10,000+ pages, the dev loop, serverless cold start and Linux. The fairness caveats in RESULTS.md (Astro's `build.concurrency: 1`, Sätteri's native Markdown, no Astro counterpart to budgets) still apply. swift-astro now also renders on every core.

## Reproduce

```bash
cd benchmarks && SWIFT_ASTRO_PATH=../swift-astro ./bench.sh 5
```

```bash
python3 summarize.py results-after-fixes/raw.csv
```

## Follow-up: is 4.22 s against 4.20 s a real tie, and where does the time go?

Run on 2026-10-19 after the main re-run, on AC power, with load average 6–8.

### The cold tie was noise, and the budget pass was most of swift-astro's time

The main run's cold site builds were 4.20 s for Astro (runs 4.16–6.05, mean 4.68 ± 0.81) and 4.22 s for swift-astro (3.99–4.31, mean 4.19 ± 0.13). With five runs each, those are indistinguishable.

To separate the budget pass, a new `fresh` step in `bench.sh` (`STEPS=fresh`) builds into an empty `dist/` with the compiled binary kept. It alternates with Astro's cold build, five runs each:

| Site build into an empty output directory (5,000 posts) | Median (min–max) | Mean ± SD | Peak RSS |
| --- | --- | --- | --- |
| Astro 7.4 (parity), cold | 3.24 s (3.16–3.85) | 3.35 ± 0.28 | 2.7 GB |
| swift-astro, budgets on (`brotli -q 5` estimate) | 3.08 s (2.98–3.13) | 3.06 ± 0.06 | 93 MB |
| swift-astro, budgets off | **0.60 s** (0.59–0.62) | 0.60 ± 0.01 | 79 MB |

- **Without budgets, swift-astro builds 5,000 pages about 5× faster than Astro.** That run loads and renders 5,000 Markdown posts, hashes each page for its ETag, and writes everything. Astro has no budget feature, so this is the closest like-for-like comparison.
- **With budgets on, the budget pass costs about 2.5 s,** roughly 80% of the build.
- **Where those 2.5 s go:** a `sample` profile shows the build's threads mostly idle while the external `brotli` processes run. About 0.9 s of thread time goes to hard-linking the 5,000 written files into a scratch folder for brotli, plus unlinking them afterwards. The cost is process and file-system overhead, not rendering.

### Compile time

**Cold compile, by target.** Each target was built on its own, in dependency order, in release mode from a fresh scratch folder. Every step carries about 1.4 s of SwiftPM overhead: `CZlib`, a system-library target with nothing to compile, took 1.4 s. The "net" column subtracts that.

| Target | Wall (s) | Net of overhead (s) |
| --- | --- | --- |
| SwiftAstro (framework) | 7.6 | ~6.2 |
| SwiftAstroCodegenCore (plugin tool library) | 4.6 | ~3.2 |
| Elementary | 3.9 | ~2.5 |
| cmark-gfm | 3.4 | ~2.0 |
| BlogSite (the site) | 3.3 | ~1.9 |
| SwiftAstroCodegen (plugin tool) | 2.6 | ~1.2 |
| SwiftAstroShared | 2.5 | ~1.1 |
| cmark-gfm-extensions | 2.1 | ~0.7 |
| BlogShared | 1.8 | ~0.4 |
| CZlib | 1.4 | 0 |
| Link and the rest | 1.9 | – |

A parallel cold release build took 15–19 s (17.7 s median in the main run). The critical path is Elementary → SwiftAstro → BlogSite → link. The plugin tool (SwiftAstroShared → CodegenCore → Codegen) runs alongside it, but it has to finish before the site's targets can compile.

**The site's own code type-checks quickly.** `-debug-time-function-bodies` puts its slowest function body at 7 ms (the Markdown loader's date parser), and page bodies built with result builders at 3–4 ms. Type-checking the site isn't the cost; compiling and optimizing the dependencies is.

**Debug against release** (one run each, so treat these as indicative):

| | Release | Debug |
| --- | --- | --- |
| Cold compile (after resolve) | 15–19 s | 7.6 s |
| No-op `swift build` | 2.5 s | 1.7 s |
| Edit one line in the site target, rebuild | 5.8 s | 1.9 s |

The edit numbers are for a one-line string change in `main.swift`, and the binary was confirmed to be rebuilt. Most of the debug edit time is SwiftPM planning and re-running the build plugin, not compiling.

### What this suggests

1. **Make the budget estimate in-process.** Measuring each page inside its render task (Apple's Compression framework, or zlib on Linux) would remove the processes, hard links and temporary files. On the evidence of the before-fix profiles, it should cost a few hundred milliseconds spread across cores rather than 2.5 s. Keep the `brotli` binary for `Budgets(measurement: .exact)`.

   A vendored brotli C encoder is the other option: true brotli in-process, but it would add compile time. It wasn't measured.
2. **Use debug builds for the dev loop.** That means about 2 s from edit to binary and 7.6 s cold, against 5.8 s and 15–19 s in release. Release only matters for deploys and large builds.
3. **Compile time is mostly the framework and the plugin tool.**
   - **SwiftAstro (about 6 s):** the obvious target. Finding out which files dominate needs `-driver-time-compilation` inside that package, which was not run here.
   - **The plugin tool (about 4.4 s):** it runs on every cold build before any site code compiles. Making it smaller (for example, no Foundation in the tool) would shorten that path.
   - **SwiftPM planning (about 1.4–1.7 s):** paid on every build. The framework can't fix it directly; the build plugin re-running whenever any source file changes is part of it.

## Follow-up 2: in-process budget estimate

The default `Budgets(measurement: .estimate)` now measures each page inside its render task, with no external processes, hard links or temporary files. On macOS it uses brotli level 2 from Apple's Compression framework; on Linux, zlib level 6. `Budgets(measurement: .exact)` still runs `brotli -q 11`.

The fresh step was re-run on 2026-10-19, on AC power with load average 7.6–8.7. Its Astro runs are now labelled `astro-fresh`, so they don't mix with the main cold run. The superseded rows from the `-q 5` estimate are kept in `results-after-fixes/fresh-brotli-q5.csv`.

| Site build into an empty output directory (5,000 posts) | Median (min–max) | Peak RSS |
| --- | --- | --- |
| Astro 7.4 (parity), cold | 3.24 s (3.21–3.71) | 2.1–2.8 GB |
| swift-astro, budgets on (in-process estimate) | **0.66 s** (0.65–0.74) | 87 MB |
| swift-astro, budgets on (previous `brotli -q 5` estimate) | 3.08 s (2.98–3.13) | 93 MB |
| swift-astro, budgets off | 0.61 s (0.59–0.61) | 79 MB |

- **With budgets on, swift-astro now builds 5,000 pages about 5× faster than Astro.** The budget pass dropped from about 2.5 s to about 0.06 s.
- **How far the estimate is from `-q 11`.** Over the 5,001 pages, `-q 11` totals 15.7 MB. `brotli -q 2` (a stand-in for Apple's level-2 encoder, which isn't identical) totals 19.0 MB, 21% more. zlib level 6 totals 18.6 MB, 18% more.
- **What that means for budgets.** The estimate overstates shipped size by about a fifth, so a route nearing its limit is flagged early rather than late. `.exact` is there for a precise number.

Combined with the main run, a cold total for this site would be about 17.7 s of compile plus 0.7 s of site build. That cold total was not re-measured, because the compile step doesn't depend on the budget method.

## Follow-up 3: Astro tuned, Astro's Rust compiler, and 10,000 posts

Run on 2026-10-19 on AC power (every row; `results-after-fixes/raw.csv`), at load average 4–9. A first attempt at the 10,000-post step was stopped when the Mac switched to battery. Its rows are kept in `results-after-fixes/10k-interrupted.csv` and not used. The 10,000-post corpus is `generate_posts.py --count 10000` (same seed): 10.2 million words, 86 MB.

### Astro's "experimental Rust compiler" is already the default

Astro 7.4 compiles `.astro` files with `@astrojs/compiler-rs` 0.5.2 unconditionally. `astro/dist/core/compile/compile.js` imports `transform` from it, and the Go `@astrojs/compiler` isn't installed. There's no flag to turn on, and every Astro number in RESULTS.md and here already used the Rust compiler. It compiles the handful of `.astro` templates, not the 5,000 Markdown posts, which Sätteri (also Rust) renders.

### Astro tuning tried

New environment switches in `astro-site/astro.config.mjs`:
- `BENCH_ASTRO_CONCURRENCY=N` sets `build.concurrency` (default 1);
- `BENCH_ASTRO_PARALLEL=1` and `BENCH_ASTRO_WORKERS=N` set `experimental.parallelPrerender`;
- `BENCH_ASTRO_INCREMENTAL=1` sets `experimental.incrementalBuild`.

| Setting | Effect here |
| --- | --- |
| `build.concurrency: 32` | The only setting that helped: about 10% faster on cold builds. Values of 10 and 32 were tried in smoke runs; 32 is used below. |
| `experimental.parallelPrerender` (10 workers) | **Slower**, and much heavier: 12.5 s and 11.6 GB at 10,000 posts, against 5.9 s and 3.9 GB without it. Page generation took longer in Astro's own log too. |
| `experimental.incrementalBuild` (with concurrency 32) | About 10% faster on an unchanged rebuild (6.61 s against 7.36 s), about what concurrency alone gives. It doesn't skip unchanged pages here. |

### 5,000 posts: Astro tuned against swift-astro

Site build into an empty output directory. The Astro default and swift-astro rows pool 10 runs: 5 from follow-up 2 and 5 here.

| Configuration | Median (min–max) | Mean ± SD | Peak RSS |
| --- | --- | --- | --- |
| Astro 7.4, default (`concurrency: 1`) | 3.32 s (3.17–3.85) | 3.35 ± 0.18 | 2.2–2.8 GB |
| Astro 7.4, `concurrency: 32` | 2.97 s (2.77–3.40) | 2.99 ± 0.26 | 2.2–2.8 GB |
| swift-astro, budgets on (in-process estimate) | **0.70 s** (0.65–0.77) | 0.69 ± 0.04 | 87 MB |
| swift-astro, budgets off | 0.61 s (0.59–0.62) | 0.60 ± 0.01 | 79 MB |

Against Astro's best setting, swift-astro is about **4.2× faster**, using about 1/30 of the memory.

### 10,000 posts

| Measurement | Astro default | Astro `concurrency: 32` | Astro `parallelPrerender` (10 workers) | swift-astro |
| --- | --- | --- | --- | --- |
| Cold build, total (s) | 5.94 (5.68–6.54) | **5.38** (4.73–5.70) | 12.5 (12.1–15.1) | 16.8 (15.6–17.2) |
| └ compile (s) | – | – | – | 15.0 (14.1–15.3) |
| └ site build (s) | 5.94 | 5.38 | 12.5 | **1.84** (1.57–1.94) |
| Site build into an empty `dist/`, budgets off (s) | – | – | – | 1.47 (1.27–1.59) |
| Warm build, total (s) | 7.36 (6.87–7.67) | 6.61 (5.94–6.88), with `incrementalBuild` | – | **2.97** (2.86–3.80) |
| └ no-op `swift build` (s) | – | – | – | 2.00 (1.96–2.67) |
| └ site build (s) | 7.36 | 6.61 | – | **0.93** (0.88–1.13) |
| Peak RSS, site build | 3.9 GB cold / 3.8 GB warm | 3.8 GB | 11.6 GB | **154 MB** cold / 162 MB warm |

- **Site build: swift-astro is about 2.9× faster than tuned Astro** (1.84 s against 5.38 s), budgets included. An unchanged rebuild is about 7× faster (0.93 s against 6.61 s).
- **Cold total: tuned Astro is still about 3.1× faster** (5.38 s against 16.8 s). swift-astro's compile step (15 s) doesn't grow with content, so Astro's lead shrinks as sites grow; it was about 5× at 5,000 posts.
- **Memory:** about 25× less (154 MB against 3.8–3.9 GB).
- **Output:** a 10,000-post smoke build had identical structure on all 10,002 pages, and `sitemap.xml` and `robots.txt` were byte-identical.

**Scaling from 5,000 to 10,000 posts.** Astro's cold site build grew 1.8× (3.32 → 5.94 s). swift-astro's fresh budgets-off build grew 2.4× (0.61 → 1.47 s), and its cold site build 2.6× (0.70 → 1.84 s). So swift-astro scales a little worse than linearly here, and its lead narrows from about 4–5× to about 3× in site-build time. Where the extra time goes wasn't profiled. Likely candidates are the benchmark's own Markdown loader (86 MB of Markdown into memory first) and the file system.

### What this means

- **Every build where only content changed:** swift-astro's site build is 3–7× faster than Astro at its best setting, at 1/25 to 1/30 of the memory. That's the case that matters for content sites, once the binary is built.
- **A build from nothing:** tuned Astro still wins, by 3–5× at these sizes, because of compiling. If the 5,000→10,000 trends held, the crossover would be around 55,000 posts. Tuned Astro's site build grows about 0.48 s per 1,000 posts, swift-astro's about 0.23 s, and swift-astro's compile stays at about 15 s. That is a straight-line extrapolation from two points, not a measurement, and Astro's memory growth (3.9 GB at 10,000 posts) may stop it first.
- **Astro has no switch for this gap.** Parallel prerendering made Astro slower and heavier here, the Rust compiler is already on, and incremental builds don't skip unchanged pages. Higher concurrency is the only setting that helped, by about 10%.
