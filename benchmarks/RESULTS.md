# Phase 1 benchmark: 5,000-page Markdown blog, swift-astro vs Astro

Run 2026-10-16 on one machine. Both sites read the same 5,000 Markdown files and write equivalent HTML. Each configuration ran 5 cold and 5 warm builds; the tables give the median and the range (min–max).

**Short version.** Astro 7.4 wins on build time, and swift-astro wins on memory. The DESIGN.md expectation that Swift is faster on large warm builds did not hold:
- As shipped, swift-astro cannot build this site at all: it crashes past about 4,090 pages.
- With that crash patched, a warm build takes 56 s against Astro's 5.8 s.
- With a second, 3-line fix, swift-astro's own build step takes 5.0 s, about the same as Astro. Its total is still 10.7 s, because a no-op `swift build` runs first.

Page rendering itself is fast (about 1.4 s for 5,000 pages). The time goes to the build pipeline around it (see swift-astro gaps). Cold builds favour Astro by about 30× at 5,000 pages and about 120× at 50 pages. swift-astro's build process peaks at about 150 MB, Astro's at 2.1–2.7 GB.

## Results

### 5,000 posts

"Total" for swift-astro is `swift build -c release` plus running the site binary. Package resolution is listed separately and is not in the total. For Astro, total is `astro build`.

| Measurement | Astro 7.4 (parity) | Astro 7.4 (defaults: Shiki) | swift-astro as built (brotli -q 11 budgets) | swift-astro, Apple brotli budgets | swift-astro, + quadratic-lookup fix |
| --- | --- | --- | --- | --- | --- |
| Cold build, total (s) | **3.67** (3.36–4.31) | 7.21 (5.98–7.41) | 116 (101–123) | – | – |
| └ resolve (s, not in total) | – | – | 8.93 (6.82–9.45) | – | – |
| └ compile (s) | – | – | 57.4 (48.7–65.8) | – | – |
| └ site build (s) | 3.67 | 7.21 | 56.4 (49.5–59.0) | – | – |
| Warm build, total (s) | **5.80** (3.91–11.0) | 6.45 (4.00–11.3) | 56.3 (53.9–103) | 15.4 (14.0–36.7) | 10.7 (6.8–14.4) |
| └ no-op `swift build` (s) | – | – | 3.19 (2.35–4.19) | 2.47 (2.17–5.66) | 3.46 (2.27–6.09) |
| └ site build (s) | 5.80 | 6.45 | 53.1 (51.0–98.4) | 13.1 (11.8–31.0) | **5.01** (4.48–10.9) |
| Peak RSS, site build (MB) | 2141 (1951–2338) warm; 2707 (2197–2763) cold | 2360 warm; 2518 cold | **153** (137–154) | 141 | 142 |
| Peak RSS, compiler (MB, largest single process) | – | – | 1154 (1131–1168) cold; 290 warm | – | – |
| Pages (HTML files) | 5,002 | 5,002 | 5,002 | 5,002 | 5,002 |
| Output size (`dist`, bytes / files) | 53.9 MB / 5,006 | – | 54.9 MB / 5,009 | same | same |

Cold rows were measured only for the default configuration of each side. The compile step does not depend on the budget method, so a cold build with Apple brotli would be about the cold compile plus that column's site build.

### 50 posts (DESIGN.md's "small site, cold build" row)

| Measurement | Astro 7.4 (parity) | swift-astro as built |
| --- | --- | --- |
| Cold build, total (s) | **0.93** (0.55–1.76) | 113 (44–155) |
| └ compile (s) | – | 112 (43–154) |
| └ site build (s) | 0.93 | 0.97 (0.68–1.76) |
| Warm build, total (s) | **0.90** (0.54–1.98) | 4.97 (2.74–5.86) |
| └ no-op `swift build` (s) | – | 4.35 (2.29–4.52) |
| └ site build (s) | 0.90 | **0.62** (0.44–1.34) |
| Peak RSS, site build (MB) | 405 cold / 383 warm | **17** |

The 50-post Swift cold compile range (44–155 s) is the noisiest number here: load average was 13–78 during those runs (see Noise). The 5,000-post cold compile, at load 6–19, took 49–66 s, which is the better estimate of the compile cost.

### Output equivalence

`compare_outputs.py` parses every HTML page on both sides and compares elements, attributes, text and parsed JSON-LD.
- **Structure:** all 5,002 pages are identical except for three things the script normalizes:
  - Astro gives Markdown headings `id` slugs; cmark-gfm does not. Run with `--strict` to count these: then only the 2 non-Markdown pages match.
  - swift-astro adds `integrity` and `crossorigin` to its stylesheet `<link>`.
  - Hashed asset names differ, and Astro serves the favicon from `/favicon.svg`.
- **Byte-identical:** `sitemap.xml` and `robots.txt`.
- **Files only one side writes:** swift-astro also writes `_headers` (security headers plus `Last-Modified` for every page), `_redirects` and the `.swift-astro-build` page index. Astro has no built-in equivalent, and these account for most of the 1 MB size difference.
- **Example page:** a 1,000-word post is 10,656 bytes from swift-astro and 10,635 from Astro.

## Against DESIGN.md's Performance expectations

| Scenario (DESIGN.md) | Expectation | Measured here | Verdict |
| --- | --- | --- | --- |
| Rendering 10k+ static pages, warm build | Swift likely faster | 5,000 pages, so half the scale:<br>• as built: crashes;<br>• patched: 56 s vs Astro's 5.8 s;<br>• with Apple brotli: 15.4 s;<br>• plus the lookup fix: 10.7 s total, 5.0 s for the build step itself. | **Not confirmed.** Swift renders fast, but the framework's build pipeline loses. Even fully fixed, the step that renders and writes pages only ties Astro, and the no-op `swift build` (2–4 s) is overhead Astro does not pay. |
| Small site, cold build | Astro likely faster or comparable | 50 pages: 0.9 s vs about 1–2 min | **Confirmed, and "comparable" is too generous.** It is about 120×, and about 30× at 5,000 pages (3.7 s vs 116 s): the cold cost is compiling the dependency graph. |
| Peak memory (not in the table; DESIGN asks for it) | – | about 150 MB vs 2.1–2.7 GB at 5,000 pages; 17 MB vs 400 MB at 50 | swift-astro uses 15–24× less memory. The compiler's largest process peaks at about 1.15 GB during cold builds. |
| Dev edit-refresh, serverless cold start, I/O-heavy | – | Not measured | Out of scope for this benchmark |

The premise behind the large-build expectation is native rendering against JavaScript rendering. Astro 7.4 weakens it in two ways:
1. Its default Markdown processor is now Sätteri (`@astrojs/markdown-satteri` 0.4.4 on `satteri` 0.10.5), a native Rust engine. All 5,000 posts sync in under a second on a cold build.
2. Astro generates 5,000 pages in about 1.5–4 s.

Both sides therefore render Markdown in native code. What Swift has left is rendering the templates (about 1.4 s, with known waste) and the memory profile.

## What was built

- **`generate_posts.py`.** Writes 5,000 posts from seed 20261016, about 5.1 million words in total, 44 MB on disk.
  - Frontmatter: quoted `title`, ISO `date`, `summary`, and a flow list of `tags`.
  - Each body is 500–1,500 words: `##` and `###` headings, paragraphs with inline code, bold, italic and links, bulleted and numbered lists, fenced code blocks in Swift, JS and Bash, and block quotes.
  - Python standard library only.
- **`swift-site/`.** A SwiftPM package that depends on swift-astro by path.
  - `SWIFT_ASTRO_PATH` picks the checkout; by default it is the real `../../swift-astro`.
  - `routes.manifest` declares `home /` and `post /posts/:slug`.
  - Pages: `HomePage` (the 50 newest posts, with `.collection` JSON-LD) and `PostPage` (one per post, with `.article` JSON-LD and the body through `RawHTML(unsafe:)`). There is also a not-found page, plus `Site` with the sample's stylesheet and favicon.
  - **Markdown loader:** written for the benchmark, because phase 1 has no collection loader. `PostLoader.swift` parses the frontmatter subset that the generator writes and renders bodies with cmark-gfm 0.8.0 (swiftlang/swift-cmark) with the GFM extensions.
  - **Loader threads:** the loader parses files on every core (`BLOG_JOBS`). One single-threaded run took 15.8 s against 14.6 s, so this barely matters.
- **`astro-site/`.** Astro 7.4.0 with a `glob()` content collection over the same directory and a Zod schema.
  - Templates: `Base.astro` reproduces swift-astro's document: the same head tags, JSON-LD `@graph`, skip link, header, `<main>` and footer.
  - Pages: the same home and post pages, `sitemap.xml` and `robots.txt` as endpoints (so the files match byte for byte), and `404.astro`.
  - The stylesheet is linked, not inlined (`inlineStylesheets: 'never'`), as on the Swift side.
  - **Parity configuration:** Sätteri with GFM on, smart punctuation off and syntax highlighting off, so its HTML matches cmark-gfm.
  - **Defaults configuration** (`BENCH_ASTRO_DEFAULTS=1`): Astro 7's own defaults, with Shiki and smart punctuation. Shiki roughly doubles the cold build (7.2 s).
- **`patched/swift-astro`.** A copy of the package, taken at about 22:24 on 2026-10-16 (before the typed `ul`/`li` change), with the two changes in `swift-astro.patch`:
  1. Run `brotli` in batches of 1,000 files instead of one process for every file. Without this, the build crashes.
  2. Add `SWIFT_ASTRO_BUDGET_COMPRESSION=apple|zlib`, so the budget pass can skip the brotli binary.
- **`patched-fast/swift-astro`.** The same copy plus `swift-astro-fast.patch`: a dictionary lookup instead of a linear search in the budget loop.
- **`bench.sh`** runs everything, `summarize.py` builds the tables from `results/raw.csv`, and the logs for every run are in `results/logs/`.

### Definitions

- **Cold, swift-astro:** `rm -rf` the scratch directory (all SwiftPM build products and checkouts) and `dist`. Then `swift package resolve` (timed separately), `swift build -c release`, and run `BlogSite build`.
  - Kept: SwiftPM's shared repository cache in `~/Library/Caches/org.swift.swiftpm`, so resolution clones from local disk, not the network.
- **Cold, Astro:** `rm -rf` `dist`, the cache directory (which holds `data-store.json`), the Vite cache, `.astro` and `node_modules/.astro`. Then `astro build`.
  - Kept: `node_modules`. Installing it is the Node counterpart of resolution and was not timed; the first `npm install` took 11 s from the network.
- **Warm:** a second build with nothing changed.
  - swift-astro: `swift build -c release` (it rechecks the plugin and links nothing), then the binary.
  - Astro: `astro build` with its caches in place. Astro's cold and warm builds do the same work and take about the same time, because the content layer still reads every file.
  - Each warm run follows a priming build of the same configuration.
- **Peak memory:** "maximum resident set size" from `/usr/bin/time -l`.
  - For the site build, this is the one process doing the work (`BlogSite` or `node`).
  - For `swift build`, it is the largest single child process (a `swift-frontend` or the linker), not the sum across parallel jobs.
- **Run order:** runs alternate between the frameworks (run 1 of each configuration, then run 2 of each, and so on), so background load and heat hit both sides alike.

## Machine and versions

- MacBook Air (Mac17,4), Apple M5 with 10 cores (4 performance + 6 efficiency), 24 GB RAM, fanless. On AC power for every reported run.
- macOS 27.0.1 (26A434). Xcode 27.0 (27A266a); Apple Swift 6.4 (swiftlang-6.4.0.34.1), swift-driver 1.168.6.
- swift-astro: the 2026-10-16 phase 1 package, copied into `patched/`. Dependencies (`swift-site/Package.resolved`): elementary 0.8.2, hummingbird 2.28.0, swift-nio 2.104.0, swift-crypto 5.0.1, swift-cmark 0.8.0. That is 26 packages in all; the full list is in `results-versions.txt`.
- Node 26.5.0, npm 11.17.0, Astro 7.4.0, Vite 8.3.4, Sätteri 0.10.5 (`@astrojs/markdown-satteri` 0.4.4), Shiki 4.5.0, Zod 4.6.7.
- brotli 1.2.0 (Homebrew), Python 3.14.6.

### Noise

The machine was not idle, and these results should be read as about ±30%, not as exact.
- **Other load:** Docker Desktop's VM (about 100% of one core), the Zed editor, the Claude app and two other Claude Code sessions working in the same project ran throughout.
- **Load average at the start of each run** (one-minute, recorded per row in `results/raw.csv`): 5–20 for the 5,000-post runs and 13–78 for the 50-post runs.
- **Outliers:** the largest numbers (103 s, 36.7 s and 11 s for warm builds) are single runs under load spikes. Medians are what to use.
- **Spotlight:** every output, cache and scratch directory is named `*.noindex`, so Spotlight does not re-index 5,000 new files after each build. An earlier attempt without this saw `mds_stores` take a full core and was thrown away.
- **Battery:** runs from an earlier attempt on battery power (Astro cold 7–29 s) were thrown away too.

## swift-astro gaps

None of these were changed in `swift-astro/`. All of them are still present in the package as of the end of this run; they were rechecked against the current source.

1. **Crashes past about 4,090 pages (blocker).** `ByteMeasure.brotliBinary` (`Sources/SwiftAstro/Budgets.swift`) passes every page as an argument to a single `Process`. Foundation rejects more than 4,096 arguments: `NSInvalidArgumentException: too many arguments (5008) -- limit is 4096`. The process aborts after rendering, so no `dist/` is written.
   - **When it happens:** whenever a `brotli` binary is found. The lookup also checks `/opt/homebrew/bin` and `/usr/local/bin` outside `PATH`, so a user with brotli installed cannot avoid it. It still crashes against the current package: the site compiles against it, including the new typed `ul`/`li`.
   - **Fix:** batch the files, as patch 1 does, or compress in process.
2. **The budget pass cannot be turned off and costs about 75% of a large build.** Every build measures every page with `brotli -q 11`, even when budgets are `.off`. Level 11 is the slowest brotli level: about 40 s of the 53 s warm build (53.1 s against 13.1 s with Apple's level-2 encoder).
   - **Options:** measure only routes whose budget is not `.off`; cache sizes by content hash; run brotli batches in parallel; or measure at a lower level and report it as an estimate.
3. **Quadratic budget lookup.** `StaticBuild.swift` (line 171 in the snapshot, 188 now) runs `planned.first(where: { $0.route.path == weight.path })` once per page. It recomputes the percent-encoded path of every planned route each time, which is 12.5 million `Routable.path` calls at 5,000 pages. A profile put about 90% of the non-brotli build time here.
   - **Fix:** a dictionary, as patch 3 does (`swift-astro-fast.patch`). The site build goes from 13.1 s to 5.0 s.
4. **Date formatters created per call.** `ISODate.timestamp` and `ISODate.display` (`Elements.swift`) build a new `ISO8601DateFormatter` or `DateFormatter` on each call, so several per page (`Time`, `article:published_time`, JSON-LD). This is the largest single cost inside rendering. Cache one formatter per language, or format by hand as the benchmark loader does.
5. **Build pipeline shape.**
   - Pages render one at a time on one thread.
   - All output (about 55 MB) is held in memory until the end.
   - The previous `dist/` is deleted, and every file is rewritten with `.atomic` (a temporary file plus a rename each).
   - About 1.7 s of the patched build is file-system calls (`rename`, `open`, `mkdir`, `unlink`, `rmdir`, `fsync`).
   - Nothing is incremental: a warm build redoes all the work, and so does Astro's.
6. **No Markdown collection loader.** Phase 1 has none, as expected (phase 4). The benchmark brings `PostLoader.swift` with cmark-gfm: a hand-rolled frontmatter subset, no schema validation and no heading ids. Astro's collection validates frontmatter with Zod and slugs headings, which is more work on the Astro side of this comparison.
7. **Cold builds compile the whole server stack.** A static-only site still compiles Hummingbird, SwiftNIO (including SSL and HTTP/2), swift-crypto and swift-certificates, because `SwiftAstro` is one target. That is most of the roughly 57 s cold compile. Splitting the static builder from the server target would cut the cold build for static sites.
8. **Minor.**
   - `SiteCommand build` has no way to pass content options, so the benchmark uses environment variables.
   - A no-op `swift build` costs 2–4 s on every warm build.
   - The phase 1 sample's stylesheet gets SRI but the favicon does not; that is a consistency note, not a cost.

## Not measured, and fairness caveats

- **Brotli budgets have no Astro counterpart.** Astro does no compression measurement, so the "Apple brotli" and "+fix" columns are the closer like-for-like comparison. They still include the budget pass, ETag and SHA-256 hashing, and the `_headers` and `_redirects` files.
- **Parallelism is uneven.** Astro ran with its default `build.concurrency: 1`, while the Swift loader parses Markdown on all cores. swift-astro renders on one thread. Neither side's parallel settings were tuned.
- **Markdown rendering for Astro is native Rust (Sätteri) by default.** The older JavaScript pipeline (`@astrojs/markdown-remark` / `unified()`) is now opt-in and was not measured.
- **10,000+ pages were not run.** The DESIGN row says 10k+, and this run is 5,000. The Swift-side costs found here grow linearly (rendering, brotli) or quadratically (gap 3), so a larger run would not favour the as-built swift-astro.
- **Not measured at all:** the dev loop, serverless cold start, and any Linux run.

## Reproduce

From `/Users/proxy-alt/Documents/Projects/swift-astro/benchmarks/`:

```bash
python3 generate_posts.py
```

```bash
cd astro-site && npm ci && cd ..
```

```bash
./bench.sh 5
```

```bash
python3 summarize.py results/raw.csv
```

```bash
python3 compare_outputs.py swift-site/dist.noindex astro-site/dist.noindex
```

`bench.sh` takes about 45 minutes. `STEPS="cold"`, `STEPS="warm"` or `STEPS="small"` runs one part. Individual builds:

```bash
cd swift-site && SWIFT_ASTRO_PATH=../patched/swift-astro swift build -c release --scratch-path .build.noindex && .build.noindex/release/BlogSite build --out dist.noindex
```

```bash
cd astro-site && node node_modules/astro/bin/astro.mjs build
```

To reproduce the crash against the real package (the default `SWIFT_ASTRO_PATH`):

```bash
cd swift-site && swift build -c release --scratch-path .build-real.noindex && .build-real.noindex/release/BlogSite build --out dist-real.noindex
```

The 50-post corpus is `python3 generate_posts.py --count 50 --out content/posts-50`, and `bench.sh` creates it if it is missing.
