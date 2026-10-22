# Building swift-astro.dev with swift-astro: friction report

For the framework's designers. This is a one-page marketing site plus docs, about, privacy and 404 pages. It was built on `swift-astro` `main` (b289264) as a new user would, depending on `../swift-astro` by path. Costs are what each problem cost me on 2026-10-21; a first-time human user would probably need two to three times as long. Every build ran on battery under a guard script, because a benchmark session was waiting for AC power.

**Internals I had to read** (the README doesn't cover them): `Exports.swift`, `StructuredData.swift`, `PageMeta.swift`, `Site.swift`, `SiteCommand.swift`, `ContentModel.swift`/`Elements.swift`, `SwiftAstroTesting`'s public API, and Elementary's attribute helpers.

## Ranked, worst first

### 1. There is no getting-started path (setup and package wiring)
- **Tried:** to follow the README from an empty folder.
- **Happened:** the README is a phase-1 report. It never shows a dependent `Package.swift`, how to apply `SwiftAstroPlugin` from another package, the `exclude:`/`resources:` lines, or a static-only `main.swift`. `SiteCommand.run(site)` appears only in prose; I read the source to learn it is `async -> Int32`. I copied the wiring from the framework's manifest and the sample, which is split across two packages. The working one-target setup is in `Package.swift` here.
- **Cost:** about 10 min, the largest single cost.
- **Workaround:** read `Package.swift`, `Examples/` and the sources listed above.
- **Should offer:** a "New site in 5 minutes" README section, and `swift package astro new --template landing`. **Planned in DESIGN.md §Developer tooling and §Adoption** (item 1). An API reference (DocC) for elements, `PageKind` and `PageMeta` is **not covered by DESIGN.md**, beyond "documentation on the Swift Package Index" in §Adoption item 8.

### 2. Head, meta and JSON-LD can't express a software project
- **Tried:** `SoftwareSourceCode` (or `SoftwareApplication`) plus `FAQPage` JSON-LD on the home page.
- **Happened:** `PageKind` has only `website`, `article`, `collection`, `profile`, `game`, `discussion` and `howTo`, and `PageMeta` takes no extra nodes. I used `RawHTML(unsafe:)` to add a second `<script type="application/ld+json">` with `JSONSerialization` and hand-escaping. The build accepted it silently, but the framework's own validator rejects it: `expected exactly one JSON-LD block, found 2`, `unknown schema.org type SoftwareSourceCode`, `unknown schema.org type FAQPage`. My tests now validate only the first block. The hand-written graph refers to the framework's `@id`s by string.
- **Also:** titles are always suffixed (`… · swift-astro`), and there's no way to add `theme-color` or other custom meta.
- **Cost:** about 10 min.
- **Should offer:** `extraSchema:` with the generated types, and FAQ markup. **Planned in DESIGN.md §Generated schema.org types (`extraSchema:`) and §Open-source projects (`SoftwareSourceCode`).** FAQPage, title templates and custom head tags: **not covered by DESIGN.md**.

### 3. `ExternalLink` can't go in a list item
- **Tried:** `li { ExternalLink(githubURL) { "GitHub" } }` in the layout's nav.
- **Happened:** `error: type 'ExternalLink<StringContent>' does not conform to the 'Sendable' protocol`. `li` requires `Sendable` content and `Link` is `Sendable`, but `ExternalLink` is not. The sample never puts one in a list, so nothing caught it. The error points at the framework's generics, not at anything I did wrong.
- **Cost:** about 5 min.
- **Workaround:** `OutboundLink`, a `Sendable` wrapper (`Layout.swift`).
- **Should offer:** make `ExternalLink` `Sendable`, and add a content-model test that puts every exported element inside `li`. **Not covered by DESIGN.md** (it's a bug).

### 4. Layout and CSS: everything is hand-written and stringly typed
- **Tried:** a full-bleed hero, alternating bands, a responsive feature grid, a two-column code section, a sticky header, dark mode.
- **Happened:** with no layout primitives, the site has 230 lines of hand-written CSS. Every band needs a `div(.class("container"))`, class names are unchecked strings, and `SiteLayout` offers only `pageHeader` and `pageFooter`, so band structure can't live in the layout. Grid and flexbox would be the main work for a Swift developer who doesn't know CSS. I learned only from the output that the hero had to be a `div`, not a `Section`, to keep its heading an `h1`.
- **Accessibility gaps:**
  - Nothing checks contrast. I computed it by hand and found two AA failures: white on the dark-mode button at 3.68:1, and light-mode links on the alternate background at 4.45:1. Both are fixed.
  - An inline `.style("color: red")` built without complaint, even though the generated CSP `style-src 'self'` blocks it in browsers.
- **Cost:** about 15 min of CSS, plus 5 min of manual accessibility checks.
- **Should offer:**
  - `Stack`, `Grid` and a container primitive: **planned in DESIGN.md §Ergonomic APIs** (phase 1, still open per README deviation 9).
  - Scoped CSS and tokens: **planned in §CSS strategy**.
  - Contrast checks: **planned in §Accessibility, Severity policy**.
  - Making anything the CSP blocks a build error: **planned in §Security headers** ("a resource the policy would block is a build error").

### 5. Assets without phase 2
- **Logo:** an SVG in `Public/` and `Img(decorative: .logoSvg, …)`. That worked first time.
- **Open Graph image:** `PageMeta(image:)` exists but isn't in the README. I drew an SVG (`design/og-image.svg`) and rendered the PNG by hand with `rsvg-convert`.
- **Fonts:** there's no font pipeline, so the site uses the system font stack.
- **Budgets:** images aren't counted. The header logo `<img>` doesn't appear in the route weights (`img 0 B requests 3`).
- **Duplicates:** `favicon.svg` and `logo.svg` have the same bytes but ship as two files.
- **CSS rebuilds:** each CSS edit needs a `swift build`, because the plugin generates the stylesheet's hash.
- **Cost:** about 5 min.
- **Should offer:** **planned in DESIGN.md §Built-in APIs (Images, Fonts)**, **§Ergonomic APIs (Social cards, phase 2)**, and **§Developer tooling** ("CSS file … no Swift build").

### 6. A code sample needs a hand-written highlighter
- **Happened:** there's no build-time highlighting, so I wrote an 80-line Swift tokenizer (`CodeBlock.swift`) for keywords, types, strings, comments and numbers.
- **Cost:** about 5 min.
- **Should offer:** **planned in DESIGN.md §Ergonomic APIs** (phase 4) **and §Integrations** (SwiftTreeSitter).

### 7. Build output is deploy-ready, but there's no way to preview it
- **What's good:** hashed assets with SRI, strict `_headers` with per-page `Cache-Control`, `Last-Modified` for the dated privacy page, a sitemap with `lastmod`, a `noindex` 404, `500.html`, and 1.7–4.5 KB of HTML per route.
- **No preview:** `serve` on a static-only site prints `this site was built without a server. Add the SwiftAstroServer product…`, so I used `python3 -m http.server`. It ignores `_headers`, so I couldn't check the CSP in a browser.
- **Should offer:** a dependency-free `preview` in `SwiftAstro` that applies `_headers`. **Planned in DESIGN.md §Developer tooling** (`swift package astro preview`); serving it without the server package is not covered.

### 8. Error messages
- **Good:** `type 'Route' has no member 'doc'`; `switch must be exhaustive` for a manifest case with no page; `routes.manifest:9: error: bad slot :slug:Uuid; use :name or :name:Int`; and build errors such as `/ ships 4.5 KB of HTML, over its 3.0 KB budget` and `/docs/ links to /about/#install with LandingPage.DocsPage.Anchors, but /about/ renders with AboutPage…`.
- **Weak:** `cannot find 'h2' in scope` gives no hint to use `Heading`; and the `Sendable` error in item 3.
- **Should offer:** a fix-it note for unexported tags. **Planned in DESIGN.md §Adoption** (item 5: "numbered fixes").

### 9. Compile times
macOS, Xcode Swift 6.4, M-series, **on battery**, debug unless noted:

| | Wall | SwiftPM's own figure |
| --- | --- | --- |
| Cold debug, `rm -rf .build` | 8.3 s | 6.5 s |
| Cold release | 13.8 s | 13.0 s |
| No-op debug | 1.3 s | 0.3 s |
| One-line Swift edit, debug | 1.9 s | 1.0 s |
| One-line edit, release | 2.7 s | 1.9 s |
| CSS-only edit, debug | about 1 s | 1.0 s |
| `build` (release binary, 4 pages) | 0.09 s | |

These were fine. Dependency resolution was already cached on this machine, so a truly first build would be slower. **Planned in DESIGN.md §Risks** (Swift compile times).

### 10. Documentation gaps in the README
Missing: the exported element vocabulary and what replaces the rest; the full `PageKind` list; `PageMeta(image:)` and `SocialImage`; `Img`'s initializers; `RawHTML(unsafe:)`; `Site.baseURL`; a site test example (`checkEveryRoute`, `SchemaOrgValidator`, `expectHeaders` are named, never shown); and how `PublicAsset` names are derived (`og-image.png` becomes `.ogImagePng`).

### 11. What I gave up on
Validated FAQ and software JSON-LD (shipped, but unchecked); web fonts; per-page social cards; a dark-mode toggle (no JS, so the site follows the system); a bare home `<title>` and `theme-color`; automated accessibility checks (I checked heading order, ids, landmarks, `th` scope, `alt` and contrast by hand); a local check of the headers.

## What went well
- Typed routes and links: renaming or mistyping a route is a compile error, and the manifest is pleasant.
- The output passed every check with no tuning: CSP, HSTS, SRI, sitemap, robots, noindex on the 404, and route weights.
- Breadcrumbs, the `Nav` landmark, the skip link, `aria-current` and `lang` came for free.
- Heading levels from nesting gave a clean outline on every page.
- Typed anchors (`Link(to: .docs, fragment: DocsPage.Anchors.install)`) are checked at build time.
- Edit-and-rebuild takes about 2 s and the site build takes 0.09 s.
- `SwiftAstroTesting` made a five-test suite cheap.

## The finished page
A sticky, translucent header holds the orange "A" logo and Docs, About and GitHub links. The hero has a soft orange and violet glow, a "Phase 1 · static sites today" pill, the headline "Websites the Swift compiler can check.", a muted subhead, an orange **Get started** button beside an outlined **View on GitHub** button, and an install hint. Six feature cards follow, three across on desktop and one on phones; two carry footnotes on phase 5 and cold compile time. A band pairs a short explanation with a dark, highlighted `PostPage` example, side by side above 60 rem. A bordered ten-row table compares Astro 7.4, honest losses included, and scrolls sideways on phones. Six `<details>` FAQs, a closing call to action and a footer finish the page. Dark mode follows the system via `light-dark()`, with no horizontal scroll at 375 px. Docs, about and privacy are prose pages with breadcrumbs; the 404 has a large gradient "404" and two buttons.
