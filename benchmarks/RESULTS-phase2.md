# Phase 2 benchmark: 5,000 posts with one image each

Run on 2026-10-21 on the same MacBook Air (Apple M5, 24 GB) as [RESULTS.md](RESULTS.md) and [RESULTS-after-fixes.md](RESULTS-after-fixes.md). Every row was on AC power, which the CSVs log per row. Medians, with ranges, over five runs, except the cold encodes (two runs each). Script: [`phase2-bench.sh`](phase2-bench.sh); images: [`generate_images.sh`](generate_images.sh).

**The site.** The phase 1 benchmark blog (`swift-site/`) built with `BLOG_IMAGES=1`:

- **Images:** every post page shows a hero `Image` from `Assets/posts/<slug>.jpg`, 5,000 distinct 1200×800 JPEGs (352 MB, about 70 KB each). They are crops of one noise canvas: fine grain that compresses worse than most photos, so encode times and file sizes are on the pessimistic side.
- **Variants:** each image gets the default widths (640, 960 and 1200) in AVIF, WebP and JPEG, so 9 variants per post and **45,000 in all**.
- **Encoder:** `swift-astro-images` with Homebrew libvips 8.18.7.

## Results

| Measurement | Median (range) | Peak memory |
| --- | ---: | ---: |
| **Cold build, images:** compile, empty build directory | 27.0 s (26.3–27.8) | 677 MB |
| └ site build, empty image cache: encodes 45,000 variants, AVIF effort 4 (default) | 1,466 s and 2,019 s (see note) | 650 MB |
| └ the same with AVIF effort 0 | 216 s (215–218) | 425 MB |
| **Warm build, images:** no-op compile | 2.31 s (2.20–2.60) | 151 MB |
| └ site build, cache and `dist/` in place | 1.71 s (1.54–3.23) | 195 MB |
| **Restore:** empty `dist/`, full image cache (CI with the cache restored) | 9.62 s (9.53–9.88) | 189 MB |

**Cold encode, effort 4.** Both runs used 11,245 and 11,472 CPU-seconds, about 0.25 CPU-seconds per variant. The wall time differs because run 1 overlapped about 10 minutes of compiler profiling I ran at low priority. Run 2, at 1,466 s (24.4 minutes), is the cleaner number. AVIF dominates: on one 1200 px image, libvips' CLI took 0.48 s for AVIF at effort 4, against 0.07 s each for AVIF at effort 0, WebP and JPEG (start-up included).

**Output.** 50,010 files and 1.2 GB in `dist/`: 45,000 variants, 5,001 pages, the stylesheets and the plumbing files.

| Format | Total for 15,000 variants | Against JPEG |
| --- | ---: | ---: |
| AVIF, effort 4 | 198.6 MB | 32% |
| AVIF, effort 0 | 238.1 MB | 38% |
| WebP | 274.9 MB | 44% |
| JPEG (progressive, quality 75) | 624.1 MB | 100% |

Effort 0 encodes about 7× faster (1,510 against 11,245–11,472 CPU-seconds for all 45,000 variants), for AVIF files 20% larger.

## Compile cost for sites without images

The same site without `BLOG_IMAGES`, with `Assets/` moved out of the target. (The plugin reads `Assets/` even when the manifest excludes it.) `main` is commit b289264, before phase 2.

| Measurement | `main` | This branch |
| --- | ---: | ---: |
| Cold `swift build -c release` | 18.64 s (18.33–20.36), 564 MB | 20.75 s (20.29–23.08), 677 MB |
| No-op `swift build -c release` | 1.42 s (1.32–1.60) | 1.31 s (1.27–1.82) |

**What the extra 2.1 s cold is.** Bisected with three package variants: `main`; `main` plus only the new codegen (the plugin's image and font readers); and this branch.

- The codegen adds nothing measurable.
- The difference is all in the `SwiftAstro` core module. Its release rebuild went from 6.4–7.0 s to 8.6–9.2 s.
- In the compiler's stats, SIL optimization grows by 1.1 s and LLVM by 0.5 s. Type-checking does not change.
- About 0.9 s comes from the new files (`Image`, `Fonts`, `ImageCache`) and about 1.4 s from wiring them into rendering, the build and the server.
- Stubbing out any single function (`Image.body`, the font CSS, the encode task group, the server's image response, the build's image step, the document head's preloads) changed nothing.

So the cost is spread over the new types and their generic specializations. Only moving `Image` and `Font` into a module that sites without assets don't compile would remove it. That is an open question, since DESIGN.md lists both as core built-ins.

**No-op builds before the package split.** While `CVips` was a target of the `swift-astro` package, every no-op build of this site took 2.2–3.5 s, with or without images. SwiftPM evaluates a declared system library's pkg-config tree on every build, whether or not the target is built. The encoder moved to its own package, `swift-astro-images`, and the no-op time is back to `main`'s.

## After moving assets out of the core (2026-10-22)

`Image`, `Font` and their build steps moved from the `SwiftAstro` core into a `SwiftAstroAssets` target, which only sites with an `Assets/` folder import. The core reaches it through a small `SiteExtension` point. A site without images doesn't compile `SwiftAstroAssets` at all: its build folder has no such module.

**The machine during these runs.** It froze system-wide (a heartbeat loop and `ps` included) for 4–16 minutes roughly every 10–15 minutes: 20 freezes in two hours. All CPU work also ran about 25% slower than the day before (`main`'s cold compile took about 59 CPU-seconds instead of 46). For both reasons, wall times are reported only for rows that overlap no freeze (from the start and end times in `raw.csv`), CPU time (user plus sys) is reported as well, and only comparisons within one run are meaningful.

| Site without images | `main` | This branch |
| --- | ---: | ---: |
| `SwiftAstro` core rebuild, release, CPU-seconds (median of 5, interleaved) | 7.0 (6.4–8.9) | 7.4 (7.0–10.2) |
| Benchmark site, cold compile, CPU-seconds (median of 5, on AC) | 59.3 (50.9–65.7) | 61.4 (60.1–62.3) |
| Benchmark site, cold compile, wall time (5 runs on battery, the only run without freezes) | 17.7 s (15.3–18.3) | 18.4 s (16.4–22.0) |
| No-op build, wall time (on AC, rows without a freeze) | 1.83 s (1.64–2.22) | 1.85 s (1.81–1.92) |

**Before the move, for comparison:** a cold compile took 18.6 s on `main` and 20.8 s on this branch, about 46 against 52 CPU-seconds. The core module's rebuild took 6.4–7.0 s against 8.6–9.2 s.

**With the move:** a site without images now costs about 0.4 CPU-seconds more in the core module (the `SiteExtension` hooks) and 2 CPU-seconds, about 3%, over a whole cold build: within the run-to-run noise of `main` itself. Two caveats:

- The wall-time row was measured on battery, which the AC-power rule excludes. It is the only run without freezes, and both columns ran under the same conditions.
- A clean wall-time number on AC still needs a healthy machine.

**The image site in the same run** (`raw.csv`, freezes excluded): warm build 3.0 s no-op compile plus a 2.3 s site build, restore 9.8 s, cold compile 41.8 s in the one clean run (88 CPU-seconds). The cold compile can't be compared with the 27 s above: the machine was slower, and `SwiftAstroAssets` is now a module of its own.

## Clean timing on AC power (2026-10-24)

`STEPS=timing ./scripts/macos-gate.sh`, which runs `phase2-bench.sh` with `STEPS="compile noop"`: the benchmark site without images, a cold release compile and a no-op build, three runs per side, the two sides interleaved run by run. The same M5 MacBook Air, on AC power throughout, with no freezes. The machine was not idle: the load average was 3.5–5.9 in the first run and 3.6–8.5 in the second, the same for both sides of each run. Rows are in `results-phase2/raw-2026-10-24.csv`.

**Run A: before phase 2 (`f5dc38a`) against `main` (`4f69270`, with the getting-started commit).**

| | `f5dc38a` | `main` |
| --- | ---: | ---: |
| Cold compile | 15.29 s (14.82–15.70) | 17.58 s (17.27–17.82) |
| No-op build | 1.21 s (1.21–1.33) | 1.57 s (1.57–1.57) |
| Peak memory, cold | 655 MB | 704 MB |

**Run B: the phase 2 merge (`84f8386`) against `main`.**

| | `84f8386` | `main` |
| --- | ---: | ---: |
| Cold compile | 16.46 s (15.84–17.92) | 18.11 s (17.67–21.40) |
| No-op build | 1.27 s (1.20–1.43) | 1.71 s (1.65–1.82) |
| Peak memory, cold | 697 MB | 697 MB |

Medians, with the range. Run B was the noisier one (one 21.40 s outlier, load up to 8.5), so only comparisons within a run are meaningful.

**What each change costs a site without images:**

- **Phase 2:** run A's difference less run B's. About +0.6 s cold (2.29 s against 1.65 s, about 4%), +42 MB peak memory (655 to 697 MB, all of it at `84f8386`), and nothing measurable on a no-op build (+0.36 s against +0.44 s). That agrees with the earlier CPU-time result.
- **Getting started (`64d38f9`):** +1.65 s cold and +0.44 s on every no-op build. The manifest change that reaches a static site is one dependency: the `SwiftAstro` target now depends on `SwiftAstroHTTP`, the localhost server behind `dev` and `preview`. The CLI, the scaffold and the command plugin are not built for a site. That dependency is the cause of the cold-compile cost. Bisected in the `swift:6.4` image (4 cores, three interleaved rounds, medians): `main` 48.2 s cold; `main` with only that dependency removed 44.1 s; the phase 2 merge 44.7 s. No-op builds there were 2.1–2.2 s for all three, within the noise. The fix moves the server out of the core: `astro dev` builds the site and serves the output with the tool.

**Run C (2026-10-25): `main` (`4f69270`) against the fix**, on AC, load average 3.1–4.9.

| | `main` | Fix |
| --- | ---: | ---: |
| Cold compile | 14.83 s (14.65–16.41) | 14.37 s (13.96–14.56) |
| No-op build | 1.43 s (1.41–1.43) | 1.43 s (1.42–1.43) |
| Peak memory, cold | 699 MB | 702 MB |

The fix saves 0.46 s cold (3%) and nothing on a no-op build. That corrects the attribution above: on the Mac the dependency is about a quarter of run B's 1.65 s cold gap, and none of its 0.44 s no-op gap. `main` itself was faster in this run than in runs A and B (14.83 s cold against 17.58 and 18.11; 1.43 s no-op against 1.57 and 1.71), so the machine's state moves these numbers more than the change does, and only comparisons within a run hold. What remains of getting started's cost needs the fix against `84f8386` in one run: run D below.

**Runs D to H (2026-10-25): what is left after the fix.** Each compares a variant (`base`) with the fix (`current`) in one run, on AC. The variants are measurement-only commits on `claude/noop-bisect` and `claude/noop-bisect-2`, each the fix with targets removed from `swift-astro/Package.swift`.

| Run | Variant | No-op, variant | No-op, fix | Cold, variant | Cold, fix |
| --- | --- | ---: | ---: | ---: | ---: |
| D | the phase 2 merge (`84f8386`) | 1.15 s | 1.57 s | 14.23 s | 14.93 s |
| E | no `Templates` resources in `SwiftAstroScaffold` (`e642297`) | 1.43 s | 1.43 s | 14.97 s | 15.20 s |
| F | no tool targets: plugin, executable, scaffold, HTTP, tooling tests (`46ec376`) | 1.14 s | 1.51 s | 14.22 s | 14.37 s |
| G | no `AstroCommand` plugin (`d16c461`) | 1.09 s | 1.42 s | 14.60 s | 14.72 s |
| H | no plugin and no `swift-astro` executable (`2507618`) | 1.13 s | 1.53 s | 14.52 s | 14.83 s |

Medians of three; ranges in `raw-2026-10-24.csv`. The load average was 1.6–6.0, except run F (up to 12.9) and one 25.26 s cold outlier in H's variant column.

- **The no-op cost is the command plugin.** Removing it alone (G) gives the phase 2 figure; removing the executable as well (H) gives nothing more, and the resources (E) cost nothing. SwiftPM evidently does per-build work for a command plugin declared anywhere in the graph, though no build runs it. Why was not investigated. The plugin was replaced by `swift run swift-astro dev|build|preview` (run J below).

**Run J (2026-10-25): `main` (`4f69270`) against both fixes** (no `SwiftAstroHTTP` in the core, no command plugin), on AC, load average 3.5–4.7.

| | `main` | Both fixes |
| --- | ---: | ---: |
| Cold compile | 15.15 s (15.09–15.35) | 13.92 s (13.84–15.01) |
| No-op build | 1.41 s (1.41–1.56) | 1.24 s (1.10–1.24) |

Together the fixes save 1.23 s cold (8%; 0.94 s by the mean) and 0.17 s per no-op build by the median, 0.27 s by the mean (1.46 against 1.19). The no-op saving is a little below the 0.33–0.40 s that variants G and H suggested, and the fixed no-op (1.24 s) sits between `main` and variant G's 1.09 s; with three runs a side, that difference is within the spread. Run I, the same comparison an hour earlier, is in the raw file but not used: the load average rose from 5 to 28 during it, and moved by 5–9 within a pair.
- **Cold compiles** differ by 0.1–0.3 s in E to H, within the noise. D's 0.70 s comes with the fix always building second while the load rose, so it is not a measured cost.

The first attempt at run A stopped after one compile pair: `phase2-bench.sh` restored `swift-site/Sources/BlogSite/Assets/` unconditionally, and a checkout without the generated images has none. Fixed; its two rows are left out.

## What changed during the benchmark

The first runs found three problems, each fixed before the final numbers:

| Found | Before | After |
| --- | --- | --- |
| Plugin inputs: listing 5,000 assets overflowed the sandbox's argument list | the build failed | one stamp file as input |
| Generated `Assets.swift`: 5,000 initializer calls (25,009 lines) | cold compile 42.5 s and 2.6 GB; every edit rebuild 17 s and 2.2 GB | 27.0 s and 677 MB; edit rebuild about 5 s and 340 MB |
| Assets in the same plugin command as the import check | every Swift edit re-read and re-hashed 352 MB of images (1.8 s) | a command of its own |
| `FileManager.attributesOfItem` on 45,000 variants (reads extended attributes) | warm site build 7.5 s | 1.7 s with `stat(2)` |
| Hard links into `dist/`, one at a time | restore 21–24 s | 9.6 s with `clonefile(2)` on every core |

The cold encode runs (`raw-run1.csv`) used the code before the last two fixes. Those fixes only change the final link step, about 20 s of the 1,466.

## Raw data and caveats

- `results-phase2/raw-2026-10-24.csv`: the clean AC timing, runs A to J (the `series` column; I is the discarded loaded run).
- `results-phase2/raw.csv`: the run after moving assets out of the core, with start and end times per row; `heartbeat-gaps.txt` lists the freezes.
- `raw-run5.csv`: the final run before the move (compile, no-op, cold compile, warm, restore). A heartbeat loop logged no stalls during it.
- `raw-run6-battery.csv`: after the move, on battery, no freezes.
- `raw-run7-freezes.csv`: after the move, unusable because of freezes.
- `raw-run1.csv`: the cold encodes and effort 0.
- `raw-run2.csv` to `raw-run4.csv`: the intermediate runs above, before each fix.
- `results-phase2-discarded/`: the first compile comparison. It still had `Assets/` in the target, so the "no images" site compiled 5,000 image symbols.
- **System-wide freezes.** Twice during the session the whole machine froze for 4–5 minutes. A heartbeat loop and `ps` stopped too, during builds of both `main` and this branch. Rows containing a freeze are in the intermediate CSVs, for example `images,cold,2,compile` at 671 s with 77 s of CPU. None is in the final run.
- **Not compared with Astro.** This run times swift-astro only. An Astro comparison would need `astro:assets` `<Picture>` with AVIF and WebP on the Astro site; that is still to do.
- Linux was not timed. On Linux the build is only checked for identical HTML (see `swift-astro/README.md`, "Phase 2 gate").
