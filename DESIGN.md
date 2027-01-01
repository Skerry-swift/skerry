# Skerry Design Doc

Updated 2026-12-23 · proxy-alt

## Summary and goals

Skerry is a full-stack Swift web framework that keeps Astro's philosophy (HTML-first output, zero JavaScript by default, built-in APIs for the hard parts of the web) while letting the Swift compiler check the whole stack.

- Authors declare intent (a page, an image, a font, a form) and the framework emits correct, accessible, fast HTML.
- Every page works with JavaScript disabled; scripts and WebAssembly only enhance.
- Server and client share one set of types: props, routes, actions and errors.
- Output is static-friendly and cacheable by default, with SSR only where data requires it.

## Non-goals

Skerry is not trying to be an Astro clone, a SwiftUI port, or a general single-page-app framework.

- **No Astro ecosystem compatibility by default.** React, Vue, Svelte, MDX and Vite plugins need a JavaScript runtime, so the core never depends on them; the opt-in JavaScript bridge (Integrations and extensibility) is the only way they are reachable.
- **No SwiftUI semantics on the web.** SwiftUI's layout model does not map to HTML and CSS, so the API is HTML-first.
- **No client-heavy app framework.** Highly interactive apps belong in a JS framework or in an opt-in island.
- **No promise of a faster cold build or dev loop.** Astro builds a small or medium site from nothing faster, and Swift compile times will trail Vite HMR; content rebuilds are faster in Skerry (see Performance).
- **No hand-maintained vocabularies.** HTML elements and schema.org types are generated or limited to the subset that matters.

## Will not build

Features that sound reasonable but would break a promise the rest of the design depends on. Each is refused for the reason given, so it does not need re-proposing.

| Request | Why not | Protects |
| --- | --- | --- |
| A global switch for `'unsafe-inline'` or `'unsafe-eval'` | It turns off the CSP site-wide to fix one page; exceptions stay per resource, by hash, with a reason | Security headers |
| "Paste your Google Tag Manager container" as a built-in | A tag manager loads unreviewed scripts chosen outside the codebase, bypassing CSP, consent, budgets and the privacy report at once; only declared, versioned scripts load | Third-party resources |
| Loading `latest` from a CDN | No integrity hash is possible for changing content | Security headers |
| Raw HTML from a CMS or user input, unsanitized | A direct route to cross-site scripting; it goes through the sanitizer or `RawHTML(unsafe:)`, which the allowlist tracks | Escaping |
| `--skip-checks` | It becomes a habit; overrides stay named, scoped and in the build report | Principle 8 |
| Exposing the whole environment to client code | Secrets leak; only `PublicEnv` fields reach the client | Environment |
| npm, or dependencies' install scripts | npm's defaults are the main supply-chain route | JavaScript bridge |
| Fingerprinting for fraud detection or attribution | Covert tracking people cannot refuse, against consent and the trust score's no-profile rule | Privacy and consent |
| A cookie wall, or rejecting made harder than accepting | A dark pattern, unlawful in the EU | Privacy and consent |
| Hashed emails sent to ad platforms automatically | Personal data shared without advertising consent; only with consent, per destination | Analytics and ads |
| Email open-tracking pixels or link rewriting on by default | Hidden tracking; opt-in only | Campaign links |
| Telemetry from the framework, however anonymous | "Phones home to no one" is worth more than usage data | Adoption |
| The Sentry browser SDK loaded directly, or session replay | Replay records what people do on a page; error reporting goes through the site's own endpoint | Error reporting |
| An accessibility overlay widget | Overlays do not fix the markup and often obstruct screen readers; the framework fixes the markup | Accessibility |
| Disabling zoom, or removing focus outlines globally | Both fail WCAG and lock people out | Accessibility |
| Blocking right-click or copying as "protection" | Protects nothing, since the HTML is downloadable, and breaks assistive tools | Accessibility |
| Visual or audio puzzle CAPTCHAs by default | They exclude disabled people; proof of work and private tokens exist so they are not needed | Spam and abuse |
| A client-side router for every navigation | Breaks the no-JS baseline, the back/forward cache and plain links; prerendering and view transitions give the speed | Principle 1 |
| Different content for crawlers or AI bots | Cloaking, against one page for everyone | People and programs |
| Client-side A/B swapping or anti-flicker snippets | Flicker, hidden content and CSP exceptions; experiments are built and assigned on the server | Experiments |
| Proof of work or bot walls on content pages | Locks out no-JS readers, crawlers and agents; write paths only | Spam and abuse |
| Notification or "install the app" prompts on page load | Intrusive and trained-away; the Smart App Banner covers the app case | App promotion |
| Autoplaying video with sound, or scroll-jacking | Hostile, and WCAG rules out unexpected audio | Accessibility |
| Components or templates loaded at runtime from a database | Gives up compile-time checking; dynamic data yes, dynamic code no | Type-safety boundaries |
| Catching every production error and returning 200 | Hides failures from monitoring, search engines and people; errors stay typed with the right status | Data loading and errors |

## Why not existing Swift tools

Existing Swift site tools are either static-only generators or a server with untyped templates; none combines static output, server rendering, typed actions and islands in one package.

| Tool | What it is | What Skerry adds |
| --- | --- | --- |
| Publish | Static site generator using the Plot HTML DSL | Server rendering, actions, islands, built-in image and font handling |
| Ignite | Static site builder with SwiftUI-style components | HTML-first API with no SwiftUI semantics, server rendering, actions |
| Saga | Code-first static site generator with pluggable readers and renderers | Typed routes, server rendering, actions, islands |
| Toucan | Static site generator using Markdown and Mustache templates | Type-checked templates, server rendering, actions |
| Vapor with Leaf | Server framework with string-based templates | Templates the compiler checks, static output by default, islands |
| Elementary with Hummingbird | Typed HTML rendering and a light server: building blocks, not a framework | Skerry builds on both and adds routing, built-in APIs, the build plugin and islands |

This comparison is from memory and was not re-checked against each project's current release.

## Design principles

Eight rules decide every API question in this document.

1. **HTML is the output contract.** Every API compiles to ordinary, accessible markup that works with JavaScript disabled.
2. **Zero JavaScript by default.** Scripts or WebAssembly ship only for explicit islands and enhancers.
3. **The baseline is always correct.** Enhancement is additive: it may trim redundancy or add convenience, never supply functionality the baseline lacks.
4. **Extract the concern.** Authors state intent (`Image`, `Font`, `Form`, `PageMeta`) and the framework decides tags, attributes, assets and ordering.
5. **Make illegal states unrepresentable.** Sum types, required parameters and exhaustive `switch` replace optional-prop sprawl and stringly-typed values.
6. **Keep escape hatches.** A raw HTML element and direct `JSObject` access exist for what the abstractions do not cover.
7. **Built for people and programs.** Reading is open and cheap for every client, writing is accountable whoever sends it, and the owner's policy for crawlers and agents is published in machine-readable form (People and programs).
8. **Open to add, closed to weaken.** Everything is extensible through public protocols and everything the framework produces is readable, but a guarantee is weakened only by a named override with a reason that the build report lists (Integrations and extensibility).

## Architecture overview

One SwiftPM package with a shared module, a server target, a client target and a build plugin keeps both sides on the same types.

```mermaid
flowchart TB
  shared["<b>Shared module</b><br/>Models, Props, Routes, Action and FormError types, content schemas"]
  server["<b>Server target</b><br/>Renders pages and components to HTML<br/>Action handlers, content collections<br/>SSE endpoint streaming HTML fragments"]
  client["<b>Client target (wasm32)</b><br/>Islands on ElementaryUI and JavaScriptKit<br/>Embedded Swift only (no Codable)<br/>Receives Props as string attributes"]
  plugin["<b>Build plugin (SwiftPM)</b><br/>Generates routes, asset symbols, island entry points and content hashes; runs image and CSS tools"]
  static["<b>Static HTML in dist/</b><br/>Cacheable pages and assets"]
  ssr["<b>SSR server binary</b><br/>Actions, SSE, dynamic pages"]
  wasm["<b>Wasm modules + loader</b><br/>One module, several islands"]
  shared --> server
  shared --> client
  server --> plugin
  client --> plugin
  plugin --> static
  plugin --> ssr
  plugin --> wasm
```

Server and client both depend on the shared module; the build plugin turns them into static HTML, a server binary, and Wasm modules with a small loader.

## Decisions

The stack is Elementary for HTML and Hummingbird 2 for the server, with prerendering by default; each choice below names the phase that first needs it. Accepted rows were decided between 2026-10-15 and 2026-10-23. Proposed rows are designs not yet accepted.

| Area | Decision | Why | Phase | Status |
| --- | --- | --- | --- | --- |
| HTML library | Build on Elementary, with a hand-designed typed layer for the 30-40 Tier 1 elements | Same author as ElementaryUI; result builders, no macros, streaming output | 1 | Accepted |
| Web server | Hummingbird 2 | Light, async/await, pairs with Elementary, can run serverless later | 1 | Accepted |
| Static vs on-demand | A route's rendering mode is its page type: `PrerenderedPage` or `OnDemandPage`, which also decides what `load` receives; the manifest declares no mode, and action endpoints are always on-demand | One source the compiler already checks; moving a route between modes changes one conformance | 1 | Accepted |
| Escaping | All output is escaped by default; raw markup only through `RawHTML(unsafe:)` | One rule instead of per-feature escaping | 1 | Accepted |
| Codegen | Result builders plus build-plugin codegen; no macros in the server core | swift-syntax made island cold builds take 4 to 6 minutes | 1 | Accepted |
| Platforms | macOS and Linux, Swift 6.4.1 | The measurements used 6.4.1; servers run on Linux | 1 | Accepted |
| Deployment | Static `dist/` plus a Hummingbird binary in a container; serverless only if the phase 1 benchmark shows cold starts matter | Simplest path that covers both outputs | 1 | Accepted |
| Images | libvips on macOS and Linux through a thin binding of our own, in a separate package, `skerry-images` (product `SkerryImages`), because SwiftPM evaluates a system library's pkg-config tree on every build of any graph that declares it; no Core Image or ImageIO | Same output everywhere and one code path to test. Core Image and ImageIO are Apple-only and cannot encode WebP. The libvips wrappers on the Swift Package Index (hokusai, swift-vips) have about 20 users between them, and Skerry needs only a few calls: resize, read dimensions, and save as AVIF, WebP or JPEG. A site without images does not link libvips | 2 | Accepted |
| Image encoding | The site's build step encodes AVIF, WebP and JPEG variants with libvips, cached by content hash in `.skerry-build`; the build plugin only generates `Image` symbols and reads dimensions | Plugin runs stay fast, and unchanged images are never re-encoded | 2 | Accepted |
| Font metrics | Read from WOFF2 directly, decompressing its tables with Apple's Compression framework on macOS and libbrotli on Linux | Works with the files providers serve, with no WOFF2 encoder | 2 | Accepted |
| Asset downloads | Fonts and icons from providers download only in `swift package skerry fetch`, which updates the lockfile; builds read the cache | Builds stay offline and reproducible, matching the integration stages | 2 | Accepted |
| Phase 2 gate | The sample site renders a hero image and two lazy images with AVIF, WebP and JPEG `srcset` and dimensions, and a local font with a preload and a computed fallback, with identical HTML on macOS and Linux; the 5,000-post benchmark with one image per post is timed cold and warm | Image bytes can differ across libvips and encoder versions, so parity is checked on HTML | 2 | Accepted |
| Assets module | `Image`, `Font`, the image cache and the asset build steps live in a `SkerryAssets` target, with no libvips, that only sites using assets import | In the core they added 2.1 s to every site's cold compile (18.6 to 20.8 s) | 2 | Accepted |
| AVIF effort | Effort 0 in development and debug builds, effort 4 in release and deploy builds, overridable; the cache key covers the effort | Effort 4 took 24 minutes cold for 5,000 images against 3.6 minutes at effort 0, for AVIF files 20% smaller; the cache makes production encode each image once | 2 | Accepted |
| Phase 3 scope | Phase 3 is split. 3a builds what its gate tests: `Action<Input, Failure>`, `FormError` with Post/Redirect/Get, `Session` and the flash cookie, CSRF tokens with the `Origin` and `Sec-Fetch-Site` checks, the always-on write-path checks (honeypot, minimum fill time, per-action rate limits, in memory) and the enhancer. 3b: the JSON form of actions with the bearer-token path, `SkerryDatabase`, route caching with the in-memory provider, and OpenAPI descriptions. The other rows that named phase 3 move to Later, each to get its own gate | Sixteen rows named phase 3 against a gate that tests one form. Phase 2 built only its gate items, and most of the moved rows (consent, analytics, campaigns, legal documents, the dev toolbar) do not depend on forms | 3 | Accepted |
| Phase 3a gate | The sample site's subscribe form works with JS off (an error and a success through Post/Redirect/Get, the error announced and its field focused) and through the enhancer from the same handler; a cross-site post and a post without the CSRF token are refused; a filled honeypot, a too-fast submit and a burst are refused; all of it on macOS and Linux, in `dev` and behind the Hummingbird server; the enhancer is the only script the page's CSP allows, and it counts toward the page's JS budget | Each part of 3a is checked end to end, through both servers that answer posts | 3a | Accepted |
| Actions module | `Action`, `FormError`, `Session` and CSRF live in a `SkerryActions` target that plugs into the core through `SiteExtension`, which gains the request body; `SiteServer`, the local `dev` server and the Hummingbird adapter pass bodies, with a size limit | No server passes a request body today (`RequestInfo` has the method and headers only, and the local server discards POST bodies), and sites without forms should not compile action code, as with `SkerryAssets` | 3a | Accepted |
| Form error text | `FormError.message` is a `String` until the i18n design settles how text is localized | `LocalizedStringResource` is in neither swift-foundation nor swift-corelibs-foundation (checked 2026-10-23), so it does not compile on Linux, where servers run | 3a | Accepted |
| CSS | Port `css_scoping.rs` (about 2.2k lines) to Swift; the `lightningcss` binary does processing | No Rust build step in the framework | 2 | Accepted |
| Sessions | `Session` on signed, short-lived cookies | The form flash cookie needs signing anyway | 3a | Accepted |
| Content | swift-markdown for Markdown, Yams for frontmatter, decoded into `Codable` schema structs | Bad frontmatter fails the build with a precise error | 4 | Accepted |
| Island UI | Thin JavaScriptKit islands by default; ElementaryUI opt-in, paid once per site | About 20 KB vs 70 to 80 KB brotli | 5 | Accepted |
| Island props | The build plugin generates hand-written decoders from the shared struct | `Codable` is unavailable under Embedded Swift | 5 | Accepted |
| JS interop | JavaScriptKit pinned to exactly 0.59.0 until ElementaryUI accepts 0.60; BridgeJS stays experimental; no WebAPIKit | Every ElementaryUI release requires 0.59.x (Island modules) | 5 | Accepted |
| Island delivery | Tiered bundles: a thin JavaScriptKit tier and an ElementaryUI tier, plus island-set bundles when they save enough | The 2026-10-16 spike: they match or beat post-link splitting with no new tooling | 5 | Accepted |
| `.astro` syntax | Stays last and optional: a standalone parser, no fork of compiler-rs or oxc | See Authoring model | 6 | Accepted |
| Accessibility checks | axe-core via Playwright against WCAG 2.2 AA, run on the sample site in CI | Catches regressions in extracted components such as Form and Dialog | All | Accepted |
| Accessibility severity | WCAG A failures are build errors unless overridden with a reason, AA failures are warnings, AAA checks are optional | Accessibility is enforced without blocking on aspirational criteria | 1 | Accepted |
| Browser floor | One setting in Baseline terms (default widely available, or a year or browserslist query) drives lightningcss lowering and the web-features check; islands have their own minimum | One floor applied everywhere, with pages still working below it | 2 | Accepted |
| Third-party modes | Third-party resources default to `.download` (self-hosted, pinned in the lockfile), with `.proxy`, `.facade` and `.direct` set per resource; proxied and direct ones add CSP origins and privacy-report entries | No third-party requests by default, and CSP and consent stay correct | 2 | Accepted |
| Consent banner | A built-in banner from a build-time consent registry, working without JS through a form action, rendered in prerendered HTML without `Vary: Cookie`, honoring GPC | Consent is correct by construction and pages stay cacheable | Later | Accepted |
| Live updates | SSE streams HTML fragments rendered by the same components, inserted with `setHTML()`; the page is complete without them | One template, and live data stays an enhancement | 4 | Accepted |
| Analytics | Server-side by default: a first-party beacon plus events from action handlers, forwarded to GA4 or other adapters; client tags such as gtag are opt-in | Accurate conversions, no third-party JS, strict CSP kept | Later | Accepted |
| Ads | Server-side ad selection by default (house, contextual, Prebid Server); client ad scripts opt-in per route and contained on a separate origin | Ad scripts are the largest privacy, security and performance risk on a page | Later | Accepted |
| Write-path protection | Honeypot, timing and rate limits always; adaptive proof of work when JS is available; vendor CAPTCHAs only as opt-in presets | Forms keep working without JS, first-party and private | 3a (always-on checks); Later (proof of work) | Accepted |
| Verification and trust | Private tokens (Safari's `PrivateToken`, Chrome's Private State Tokens optionally) skip proof of work; `.moderate(hold:)` hands `Unverified` input to the owner's function; `.requireProof` replaces `.reject` and accepts tokens; a versioned trust score; `SubmissionCheck` makes checks adjustable and addable; time-calibrated difficulty levels with a ceiling | The framework verifies and the owner decides; unverified input cannot reach publishing code by accident | Later | Proposed |
| Budgets | Per-route budgets using the accessibility severity system, zero JS by default | Turns zero JS by default into a checked promise | 1 | Accepted |
| Route history | Renamed and removed routes recorded in a typed history that generates redirects | URLs are a public contract | 1 | Accepted |
| Fixed-path files | `Site(fixedFiles: [.at("/ads.txt", .adsTxt)])` also serves a `Public/` file at a path written out in code, revalidated instead of cached forever; the build fails on a duplicate path, one under `/_skerry/` or matching a redirect, and one that collides with any other output file | `/.well-known/*`, `ads.txt`, verification files and linked PDFs need a URL that never changes, and the explicit list keeps those URLs reviewable as a public contract; generated plumbing (`security.txt`, `gpc.json`, `apple-app-site-association`) replaces entries as it lands | 1 | Proposed |
| Route table | A `routes.manifest` file generates the route enum and the per-site typealiases | Each URL shape written once, without swift-syntax or reflection | 1 | Accepted |
| Page protocols | `PrerenderedPage` and `OnDemandPage`; only on-demand `load` receives a request | Reading the request while prerendering becomes a compile error | 1 | Accepted |
| Fragments | Per-page `Anchors` enums, plus site-wide `Fragment` symbols for shared anchors | Per-page checking without scanning source | 1 | Accepted |
| Tier 3 enforcement | Build error on `import Elementary` in site targets, with a reasoned allowlist | Keeps the curated element set from being bypassed | 1 | Accepted |
| Production delivery | The server serves prebuilt `dist/` for prerendered routes; dev renders per request | The server and static hosts serve the same bytes | 1 | Accepted |
| Budget measurement | Brotli, with zlib on Linux | Budgets measure what hosts ship | 1 | Accepted |
| Redirect codes | 308 permanent and 307 temporary everywhere | 301 can turn a POST into a GET | 1 | Accepted |
| Package targets | The static builder is split from the server by package traits: the Hummingbird server and the databases are targets of the core package whose dependencies are skipped unless a site turns on the `Server` or `Database` trait. Only image encoding is a package of its own (2026-12-23; the server was a separate package from 2026-10-21) | The server stack was most of a static site's 57 s cold compile in the 2026-10-16 benchmark; after the split it was 17.7 s (2026-10-19). Traits keep that saving, with the same build times and two packages resolved, and let everything but images install from one URL | 1 | Accepted |
| schema.org types | A generated module for all of schema.org (v30.1) using per-property protocols over dictionary storage, under the hand-designed `PageKind` | Whole vocabulary in 10.6 s debug and 21 s release; stored-property shapes took 3 to 4 minutes | 2 | Accepted |
| WebSockets | Typed sockets with shared `Codable` message enums on Hummingbird's WebSocket support; SSE stays the default for server-to-client updates | Type safety across server, islands and apps; `Origin` checks, CSP and limits by default; targets without sockets fail the build | 4 | Proposed |
| Databases | No ORM: PostgresNIO and SQLiteNIO behind typed config, a pooled `context.db`, migrations and per-test databases, in a `SkerryDatabase` target behind the `Database` trait | Good drivers exist; the framework adds the wiring, and sites without a database compile none of it | 3b | Proposed |
| Extensibility | Four levels: open protocols, configurable settings with named overrides, readable build data, and closed internals behind `package` access | Extension without weakening guarantees; the open and readable levels are semver-checked in CI | 2 | Proposed |
| Integrations | Typed SwiftPM integrations that declare an envelope of routes, scripts, files and origins, choose from it at defined stages, and are pinned in the lockfile | Upgrades and choices are reviewable, and CSP, consent and budgets stay correct. Hooks exist from phase 2 as `@_spi(Integration)` for first-party packages | After 5 (public) | Proposed |
| Route caching | Server and CDN caching of on-demand responses with typed tags, route rules and `invalidate`; per-user pages never go into shared caches | Astro 7 parity with typed invalidation and no cross-user leaks | 3b | Proposed |
| SVG handling | A Swift pass that optimizes and sanitizes every SVG; deeper optimization opt-in through a pinned oxvg binary with its riskier jobs off | No Node in the build; inline SVG cannot carry script | 2 | Proposed |
| Hash algorithms | SHA-256, SHA-384 or SHA-512, chosen separately for CSP and `integrity`; defaults SHA-256 and SHA-384 | Compliance choice with short CSP headers by default; pure Swift, no swift-crypto | 1 | Proposed |
| Island browser minimum | Separate from the site floor; the loader feature-checks with `WebAssembly.validate` and leaves the HTML when a browser falls short; lowering to the first Wasm release is a phase 5 spike | Sites can set any floor while islands degrade cleanly | 5 | Proposed |
| App developer site | `AppSite` from the app's declaration, with a customization ladder (text slots, themes, replaced parts, eject, own pages); themes are integrations for any page type | Swift app developers are the audience to win; the site reads the app project instead of retyping it | 2 | Proposed |
| App promotion | One `App` declaration generates universal links, banners, badges, QR codes, App Store details, JSON-LD and Apple-platform files, optionally read from the Xcode project | The website, app and store listing stay consistent | 2 | Proposed |
| Legal documents | Owner-written Markdown with generated factual sections from the privacy registry, kept versions, `rel` links and typed acceptance | Policies cannot quietly drift from what the site does | Later | Proposed |
| Example projects | A Starlight-like docs site that becomes the real documentation, and an Example IdP that exercises the complex APIs, JS interop and integrations | Each example tests one end of the framework and helps adoption | 2 | Proposed |
| Apple package | `skerry-apple` with `AppDeclaration` (dependency-free, imported by apps) and `SkerryAppSite` (the web side), built on `@_spi(Integration)` hooks | Apple's yearly cycle, compile time for non-app sites, and a real test of the integration API | 2 | Proposed |
| Official integrations | A small first-party set chosen by need, risk or extension-point coverage, in two waves; the rest community-made with a verified mark | Maintenance stays bounded while common and risky needs are covered | 2 | Proposed |
| GA4 delivery | `.simple` through the Measurement Protocol by default; `.advanced` through the Data Manager API for Google Ads and Google Cloud deployments | Small sites keep a one-secret setup; advertisers get encryption, errors and several destinations | Later | Proposed |
| Guided deploys | `deploy setup` builds in GitHub Actions and uploads to the host; `deploy check` verifies the live site | Swift developers can publish without learning each host | 1 | Proposed |
| Shared route enum | `routes.manifest` also generates the app's deep-link parser, in `AppDeclaration` | One typed route for the site, universal links, Handoff and app navigation | 2 | Proposed |
| Actions as APIs and agent tools | Each action also generates an OpenAPI description, a JSON endpoint and an MCP tool, with the same validation and checks | Programs and agents use the site without a second backend; settles JSON actions | 3b | Proposed |
| Website privacy manifest | A machine-readable manifest, the policy's generated section and the consent banner from one registry, checked against the app's `PrivacyInfo.xcprivacy` | The site, app and store tell one privacy story | Later | Proposed |
| Native app content | Content builds into a typed content bundle that the site renders as HTML and apps render natively with SwiftUI, TextKit 2 and Core Text | Accessible, native help and legal text in the app from the same source | 4 | Proposed |
| Build provenance | A publishable build report of checked guarantees and a signed Sigstore/SLSA provenance record | Verifiable deployments for security-minded sites | Later | Proposed |
| Prefetching and prerendering | Speculation rules generated from typed routes and sent by header; framework scripts wait for activation; preconnects, preloads and Early Hints generated; pages kept back/forward-cache eligible | Fast navigation without hand-written patterns or CSP exceptions | 2 | Proposed |
| Campaign links | Typed `Campaign` values build UTM and App Store campaign tags; arrivals are parsed, attributed server-side and stripped from the address bar; click IDs need advertising consent | Consistent reports with no personal data in tags | Later | Proposed |
| Email campaigns | `Email` is `.marketing(campaign:)` with tagged links and one-click unsubscribe, or `.transactional` with none; provider tracking off by default | Correct attribution without tagging security links | Later | Proposed |
| Experiments | Typed experiments rendered at build and assigned at the edge or server, in layers that are exclusive or independent; style experiments change only design tokens through an attribute | A/B tests without client scripts, flicker or broken caching | 4 | Proposed |
| Core Web Vitals | Build checks for reserved space, the likely LCP element and late insertion; vitals with attribution from the first-party beacon; lab budgets in the Playwright job | Sites pass by construction and regressions are caught | 2 | Proposed |
| Skeletons | `Deferred` with `.redacted()` placeholders made from the real component, streamed in one response with declarative shadow DOM | No layout shift and no second skeleton to maintain | Later | Proposed |
| Environment schema | `EnvField` property wrappers declare key, type, scope, default and description; compile-time scopes; generated `.env.example`, VS Code snippets, Xcode scheme variables and docs; `dev_` generated development values | A fresh clone runs, and production can never use development secrets | 2 | Proposed |
| Dev toolbar | A development-only toolbar with route, audit, islands, privacy, experiments, search, campaign, simulation and source panels; integrations add panels | Every framework decision is visible on the page being edited | Later | Proposed |
| Layout primitives | `Stack`, `Spacer`, `Grid`, `Overlay`, `ScrollView` and frame and padding modifiers with SwiftUI names, generating flexbox, grid, logical properties and container queries into the stylesheet | Familiar to Swift developers while staying plain CSS; closes the phase 1 open item | 1 | Accepted |
| DocC documentation | DocC is the documentation format for Swift packages, Skerry's included; the docs theme reads `.docc` catalogs and plain Markdown with the same directives; a loader renders RenderNode JSON instead of hosting DocC's JavaScript app; samples are compiled `@Snippet`s; coverage, curation and link checks | One source for Xcode and the site, zero-JS pages with the site's checks, and samples that cannot drift | 2 | Accepted |
| JavaScript bridge | An opt-in `skerry-js` package with a shared pool of Bun or Node workers, typed calls, packages declared in envelopes; Bun, pnpm or Yarn, never npm; install scripts off, frozen pinned installs, a minimum release age, offline workers without secrets | JavaScript-only tools without each integration running its own processes, and without npm's supply-chain defaults | After 5 | Proposed |
| Error reporting | Client errors, browser reports and server errors collected first-party, cleaned on the server and forwarded in Sentry's protocol; errors only, no replay, no identifiers by default | Error tracking without a third-party SDK, CSP exceptions or tracking | Later | Proposed |
| Will not build | A list of refused features, each with its reason and the promise it protects | Keeps settled questions settled | All | Accepted |
| Name | The project is renamed **Skerry** (a small rocky island, after the islands architecture), dropping "swift-astro" and `_astro/` so it does not borrow Astro's brand. Names: GitHub org `skerry-swift` (or `skerrydev`), package `skerry` with products `Skerry`, `SkerryServer`, `SkerryAssets`, `SkerryImages`, `SkerryJS` and `SkerryApple`, the `skerry` command and `swift package skerry` plugin verb, `/_skerry/` paths and a `.skerry-build` folder; npm, only for the bridge, under `@skerryjs` or `skerry-*` since `@skerry` is taken. Atoll (a 5,000-star Swift macOS app and a software trademark), Holm (a Python web framework of the same kind) and Cay (sounds like "key") were rejected | Clean search results and no Swift or framework clashes; trademarks were checked only through aggregators, so a direct USPTO and EUIPO search comes before launch | All | Accepted |

## Authoring model

Swift-native components are the primary authoring model; `.astro`-style files are optional sugar that compiles down to them.

|  | `.astro` files (transpiled) | Swift-native (result builders, macros) |
| --- | --- | --- |
| Type checking | Only after codegen; errors point into generated code unless `#sourceLocation` is maintained | Native: the Swift compiler sees the real source |
| Editor support | Needs a custom language server | Xcode and SourceKit-LSP work unchanged |
| Template expressions | Custom parser required | Plain Swift |
| Familiarity | Astro users feel at home | Reads like SwiftUI or Elementary |
| Reuse of compiler-rs | Only CSS scoping and the grammar spec; its parser and codegen are JS/TS-specific | None needed |

The headline feature is type checking, and a transpiled format is exactly where type checking is weakest, so the native model comes first.

**Role of `withastro/compiler-rs`.** It is a thin layer: the `.astro` parser lives in Astro's fork of oxc (`withastro/oxc`, `oxc_parser` with an `astro` feature), and compiler-rs only prints JavaScript from that AST. This was verified by reading both repos (compiler-rs `342e266`, oxc fork `e5e100a`); nothing was built or run.

- **Frontmatter** is located by a JavaScript-aware fence scanner (strings, template literals, comments, regex literals), then parsed as TypeScript by a second parser run over the slice.
- **Template expressions** and attribute values are parsed as JS `Expression` nodes and can contain nested elements.
- **Codegen** (`astro_codegen`) emits JS against Astro's JS runtime (`$$render`, `$$createComponent`), so a Swift backend is a rewrite, not a patch.
- **Opaque frontmatter or expressions** would need new variants on generated `oxc_ast` nodes in the oxc fork, which means maintaining a fork of a fork.

**Decision: do not fork compiler-rs or the oxc parser.** When `.astro` syntax is added, write a small standalone template parser (HTML elements, attributes, `{expression}` with Swift-aware brace and string scanning, plus a Swift-aware frontmatter fence scanner) and a Swift emitter. Reuse the language-independent pieces: `css_scoping.rs` (about 2.2k lines of CSS scoping), the template grammar in `docs/SYNTAX_SPEC.md`, and the directive semantics. Upstream contributions, if any, are small ones such as a language-aware fence scanner or exposed spans.

### Phase 1 example

A page is a Swift type: the generated route enum supplies its URL, the page's protocol its rendering mode, `PageMeta` its head, and the content builder its markup. This is the API the package implements ([guide](docs/README.md)).

Routes are declared once in a manifest, and the build plugin generates the `Route` enum, its `location` and `init?(location:)`, plus the site's `Link` and `PageMeta` typealiases. Whether a route is prerendered or on demand comes from the page type that renders it:

```text
# routes.manifest
enum Route

# case    shape
home      /
about     /about
post      /posts/:slug
search    /search?q=:query&page=:page:Int=1
```

```swift
import Skerry

struct PostPage: PrerenderedPage {
    let post: Post

    enum Anchors: String, PageAnchor {  // heading ids other pages can link to
        case discuss
    }

    var meta: PageMeta {
        PageMeta(title: post.title, description: post.summary,
                 canonical: .post(slug: post.slug),
                 schema: .article(headline: post.title, published: post.date))
    }

    var content: some HTML {
        Article {
            Heading(post.title)                             // h1 here; the level comes from nesting
            Time(post.date)
            for paragraph in post.body { p { paragraph } }  // escaped
            Section {
                Heading("Discuss this post", id: Anchors.discuss)
            }
            Link(to: .home) { "All posts" }                 // aria-current when on /
        }
    }

    static func routes(in site: Site<Route>) -> [Route] { Post.all.map { .post(slug: $0.slug) } }
    static func load(_ route: Route, in context: PrerenderContext<Route>) throws -> PostPage {
        guard case .post(let slug) = route, let post = Post.find(slug) else { throw PageError.notFound }
        return PostPage(post: post)
    }
}
```

`Link(to:)` takes a `Route`, so a renamed case breaks the build instead of a link. `PageMeta` emits the title, absolute canonical URL, Open Graph tags and one JSON-LD `@graph`.

- **Registering pages.** `Site(pages:page:layout:notFound:…)` ties pages together. The `page:` closure is an exhaustive `switch` from route to page type, so a new route case does not compile until it has a page, and `pages` lists the page types whose `routes(in:)` enumerate prerendered URLs. The build checks that each route's manifest mode (`on-demand` or not) matches its page's protocol.
- **Route table.** Each URL shape is written once in `routes.manifest`, and the build plugin generates the enum with a plain `switch` and `if` chain for both directions, checking duplicate or shadowed shapes at the manifest line. The alternative, a Swift value pairing each case with its shape, was prototyped and rejected: going from a value back to its URL needs `Mirror` and string-matched case names, and reflection is unavailable in Embedded Swift, which the shared module must support for islands. The costs: jump-to-definition lands in generated code, and parameters are limited to `String`, `Int` and their optionals. Route history and other members stay in Swift extensions, and `checkEveryRoute` tests the round trip.
- **Generated typealiases.** Swift cannot infer the site's `Route` from a bare `.home` in the generic framework types, so the plugin writes `Link` and `PageMeta` typealiases into any target that depends on a manifest whose enum is named `Route`. A hand-written route enum, or one with another name, writes the two lines itself.
- **Headings.** `h1` to `h6` are not exposed. `Heading` takes its level from nesting: a sectioning element (`Section`, `Article`, `Aside`, `Nav`) goes one level deeper only after a heading has appeared around it, so a post's title is an `h1` and cards in a home-page section are `h3`.
- **Layout slots** are named `pageHeader` and `pageFooter`, since `header` and `footer` would shadow the elements inside a layout.
- **URL policy.** Paths end in `/`, canonical URLs are absolute, and the server answers paths without the slash with a 308.

## Built-in APIs

The framework owns the HTML-level concerns that sites usually hand-assemble, and each API emits plain markup that works without JavaScript. The feature list was checked against the current Astro docs (Astro 7) on 2026-10-15; the table reflects that check.

| Concern | Skerry API | Emits (no JS) |
| --- | --- | --- |
| Head and SEO | `PageMeta`, `Site` | `<title>`, meta, Open Graph, canonical, one JSON-LD `@graph` |
| Images | `Image(.hero, alt:)` with assets as generated symbols, in the `SkerryAssets` module | `<img>`/`<picture>` with `srcset`, intrinsic dimensions, lazy loading, AVIF/WebP; `sizes="auto"` on lazy images so authors need no `sizes` value ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/img)), and `fetchpriority="high"` on the hero image ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Attributes/fetchpriority)) |
| Fonts | `Font(.inter, weights:)` | `@font-face`, preload, metric-adjusted fallbacks, CSS variables |
| Content | `Collection<Post>` with a `Codable` schema | Typed queries; invalid frontmatter fails the build |
| Forms and actions | `Action<Input, Failure>` | Real `<form method="post">` handled server-side; needs an on-demand route |
| Routing and i18n | `Route` enums | Real URLs, `hreflang`, typed links |
| Navigation | `Link(to:)` | `<a href>`, prefetch via `<link rel="prefetch">` or speculation rules; prefetch is a bonus, links work without it |
| Transitions | `Page(transition:)` | CSS cross-document view transitions |
| Security headers | `Site(security:)`, phase 1 | CSP, HSTS, CORS, cross-origin isolation and related headers generated per route (see Security headers) |
| Environment | `Env` struct, phase 1; a declared schema with scopes, generated files and development values later (Environment) | Nothing; typed config checked at startup, missing values fail fast |
| Sessions | `Session`, phase 3a | Signed, short-lived cookies; also backs the form flash cookie |
| Live collections | Later | Covered for now by Live updates (SSE fragments) |
| Server islands | Not planned | Streaming HTML and SSE fragments cover most uses |

**From the Astro docs check.** Astro has no built-in SEO or head component, so `PageMeta` and JSON-LD are a differentiator, not a port. Astro's Fonts API is stable since 6.0, and its view-transitions component is `<ClientRouter />` since 5.0. Middleware became stable in 2.6, prefetching moved into core in 3.5, i18n routing became stable in 4.0, and sessions became stable in 5.7.

### Fonts

Fonts follow [Astro's Fonts API](https://docs.astro.build/en/guides/fonts/) (providers, families, downloaded files, generated fallbacks), with three changes: families are typed symbols instead of CSS-variable strings, pages declare the fonts they use instead of placing a head component, and downloads go through the third-party `.download` mode.

```swift
extension FontFamily {
    static let inter = FontFamily(
        provider: .google, name: "Inter",
        weights: .variable(100...900), styles: [.normal, .italic],
        subsets: [.latin], fallbacks: [.systemUI, .sansSerif]
    )
    static let brand = FontFamily(
        provider: .local([
            .file(.fontsBrandRegular),        // generated from Assets/Fonts/Brand-Regular.woff2
            .file(.fontsBrandBold),           // weight and style read from the file's tables
        ]),
        name: "Brand", fallbacks: [.serif]
    )
}

let site = Site(fonts: [.inter, .brand])

struct PostPage: PrerenderedPage {
    static let fonts: [FontUse] = [.inter.preload(weights: [400]), .brand]
    // meta, content and load as in the Phase 1 example
}
```

Font files are generated symbols from `Assets/`, so a missing file is a compile error; `weight:` and `style:` are optional and default to what the file's `OS/2` and `head` tables say, and `FontUse` is a typealias of `FontFamily`, so `[FontUse]` holds `.brand` and `.brand.preload(weights: [400])` alike (accepted 2026-10-21 from phase 2).

| Astro | Skerry | Why |
| --- | --- | --- |
| `cssVariable: "--font-roboto"` | `FontFamily.inter`; the variable comes from the family name (`"Source Serif 4"` becomes `--font-source-serif-4`), and `FontFamily.cssVariable` gives it to Swift code | A typo is a compile error, and Swift-side styles use the same symbol |
| `<Font />` placed in `<head>` by hand | Pages declare `fonts`; `Page` writes the `@font-face` rules and preloads | Cannot be forgotten, and preloads are per page |
| `weights: ["300 700"]` strings | `.variable(100...900)`, `.static(400, 700)` | Checked when compiling |
| `fallbacks: ["sans-serif"]` | `[.systemUI, .sansSerif]` | Generic families cannot be misspelled |
| `optimizedFallbacks` | On by default: `size-adjust` and ascent/descent overrides computed at build | Swift reads the metrics from the font file's tables, so no CoreText and it works on Linux |
| `formats` | WOFF2 only by default | Every browser at any realistic floor supports it |
| `fontData` | `FontFamily.inter.files` | Social card rendering gets file paths directly |
| Downloads cached in `.astro/fonts` (dev) and `node_modules/.astro/fonts` (builds), copied to `_astro/fonts` | The third-party `.download` mode | Lockfile entry with hash, license and fetch date; listed in the privacy report |

Providers cover a subset of Astro's, which are Adobe, Bunny, Fontshare, Fontsource, Google, Google Icons, NPM and local files. Google, Bunny, Fontshare, Fontsource and local files default to `.download`, since their fonts are mostly under the OFL. Adobe's terms forbid self-hosting its web fonts (they must load through Adobe's embed code), so the Adobe preset is `.direct`. The `@font-face` rules go into the generated stylesheet, so the CSP needs no `style-src` exception. Local font files can live in the shared module's resources, so an iOS app and the site use the same files. Subsetting to the characters a site uses, with HarfBuzz's subsetter, can come later.

#### Custom providers and capabilities

Providers are a protocol, and the built-in presets (Google, Bunny, Fontshare, Fontsource, Adobe, local files) are ordinary conforming values. A site or package can add its own, such as a commercial foundry's API or a company CDN, and it gets the same downloads, lockfile entries, privacy-report listing, generated fallbacks and per-page preloads as the presets.

```swift
public protocol FontProvider: Sendable {
    /// Modes the provider's terms allow; a `.direct`-only provider fails a `.download` request at build.
    var modes: ThirdPartyModes { get }
    /// What the provider can do on its side; the framework uses it to shape requests.
    var capabilities: FontProviderCapabilities { get }
    /// Called only by `swift package skerry fetch`, never during a build.
    func resolve(_ request: FontRequest) async throws -> [RemoteFontFile]
}

public struct FontProviderCapabilities: OptionSet, Sendable {
    static let textSubset      // returns only the glyphs for given characters (Google's `text=` parameter)
    static let unicodeRanges   // serves per-script files with `unicode-range` (Fontsource, Google)
    static let variableAxes    // serves an axis range, not just named instances (`wght@100..900`)
    static let iconNames       // serves only named icons from an icon font (Google's `icon_names=`)
    static let featureSubset   // keeps or drops OpenType features (ligatures, tabular figures)
}

extension FontFamily {
    static let corporate = FontFamily(
        provider: .custom(FoundryProvider(apiKey: Env.foundryKey)),
        name: "Corporate Sans", weights: .static(400, 700), fallbacks: [.sansSerif]
    )
    static let logo = FontFamily(
        provider: .google, name: "Playfair Display", weights: .static(700),
        glyphs: .text("Skerry"), fallbacks: [.serif]     // a wordmark needs only these characters
    )
}
```

- **A family asks for what it needs, and the provider says what it can do.** A family can ask for `glyphs: .text(...)`, `.scripts([.latin, .greek])`, `.icons([...])`, an axis range or a set of OpenType features. The fetch command passes each request to the provider when its capabilities include it.
- **When a provider can't do something, the framework does it or says so.** Missing `textSubset`: download the full file, then subset locally once the HarfBuzz subsetter lands; until then the build warns and ships the full file. Missing `variableAxes`: download the named weights instead. A request nothing can satisfy, such as `.icons` from a text font, fails the build.
- **Capabilities are typed, so a typo is a compile error,** and the lockfile records which capabilities each file was fetched with, so a changed request refetches only that family.
- **The shortcut for a CDN:** `.remote([.url("https://cdn.example.com/Brand.woff2", weight: 400)])` covers fonts on a site's own CDN without writing a provider. It has no capabilities, so subsetting falls back to the local path.
- **Providers never run during a build.** Only the fetch command has network access, so builds stay offline and reproducible from the cache.

### Icons

Icons work like fonts: icons from open sets or local SVGs are declared as typed symbols, downloaded at build, and only the icons a page renders ship, in one hashed sprite.

```swift
extension Icon {
    static let search = Icon(.lucide("search"))
    static let trash  = Icon(.lucide("trash-2"))
    static let back   = Icon(.lucide("arrow-left"), mirrorsInRTL: true)
    static let logo   = Icon(.local("Icons/logo.svg"))
    static let star   = Icon(.material("star", weight: 300, fill: true))
}

Icon(.search, label: "Search")        // role="img" with an accessible name
Icon(.star, decorative: true)         // aria-hidden, focusable="false"
Button(icon: .trash, label: "Delete")  // an icon-only button needs a label to compile
```

| Concern | Design |
| --- | --- |
| Providers | Iconify-style open sets (Lucide, Heroicons, Phosphor, Tabler, Material Symbols and others) and a local SVG folder; remote sets use the `.download` mode, so each icon's license goes in the lockfile |
| Typed names | Cases are generated for the local folder and for declared icons only, since generating whole sets of thousands would slow Swift builds; the build plugin rejects unknown names |
| Delivery | One hashed external sprite referenced with `<use>`: cached across pages, no inline script, CSP-safe |
| Styling | `currentColor` and `1em` by default, so icons follow their text like SF Symbols; multicolor icons take asset-catalog tokens |
| Accessibility | A label or an explicit `decorative` is required |
| Right-to-left | `mirrorsInRTL` flips direction-sensitive icons with `:dir(rtl)`, filled in from set metadata where it exists |
| Variants | Variable sets such as Material Symbols are fixed to one SVG per variant at build; no icon fonts |

Two exceptions to the sprite: `setHTML()` always strips SVG `<use>`, so icons inside Live-update fragments are rendered as inline SVG, and email clients rarely render SVG, so icons in an `Email` are rasterized to PNG. The shared module can map one symbol per platform, for example `AppSymbol(web: .lucide("search"), apple: "magnifyingglass")`: the app uses `Image(systemName:)` and the site the open-set SVG, since SF Symbols' license does not allow use on the web. The same pipeline generates favicons and app icons (SVG favicon with a dark variant, ICO, `apple-touch-icon`, web-manifest icons) from one SVG or the app's `.xcassets` AppIcon.

**SVG optimization and sanitizing.** Every SVG the build touches (icons and the sprite, inline SVG, SVG files used through `Image`, and the SVG favicon) goes through a Swift pass in the build plugin, which already parses each icon. It removes comments, metadata, editor namespaces and empty groups; keeps `viewBox` and drops fixed `width` and `height`; turns single-color fills into `currentColor`; prefixes `id`s so sprite icons cannot clash; and rounds numbers. For SVGs that end up inline or in the sprite it also strips `<script>`, event-handler attributes, `javascript:` URLs and `<foreignObject>`, since SVGO is an optimizer, not a sanitizer; SVGs loaded through `<img>` cannot run script. Deeper path optimization is opt-in through oxvg, a Rust port of SVGO, as an external binary like lightningcss ([oxvg](https://github.com/noahbald/oxvg), MIT). It is pre-1.0 (v0.0.9, October 2026, releasing about monthly, installed through Homebrew or Cargo) and implements 54 SVGO-named jobs, but its README says it is not a one-for-one replacement and some plugins have open correctness bugs, so the version is pinned and `inlineStyles`, `collapseGroups` and `convertTransform` stay off until those close. The older alternatives, svgcleaner and scour, are unmaintained. usvg is not used, because it converts text to paths and restructures files. Budgets count the optimized size, and the build report shows before and after.

### Worked example: structured data

A pasted production component built eight JSON-LD schemas by hand with `as any` casts and optional props that only apply to some page kinds. The typed version makes the kind a sum type, so `rating` exists only on `.game`, and an exhaustive `switch` forces a decision for `.profile` and `.collection`, which the original silently ignored.

```swift
enum PageKind {
    case website
    case game(GameInfo)
    case article(ArticleInfo)
    case discussion(ForumThread)
    case howTo(steps: [HowToStep])
    case profile(ProfileInfo)
    case collection
}

struct AggregateRating {
    let value: Double
    let count: Int            // required; never defaulted
}
```

The framework also derives breadcrumbs from the typed route hierarchy instead of title-casing URL slugs, and escapes `<`, `>` and `&` in emitted JSON so user-generated review text cannot terminate the script tag. This code is a sketch and has not been compiled.

### Generated schema.org types

Under `PageKind`, a generated module covers all of schema.org, so any schema can be expressed with property names, value types and type unions checked at compile time; a spike on 2026-10-17 and 18 found a shape that compiles the whole vocabulary in 10.6 s debug and 21 s release, so no precompiled binary is needed ([schema-spike/RESULTS.md](schema-spike/RESULTS.md)).

| Layer | What it is | Guarantees |
| --- | --- | --- |
| `PageKind` (hand-designed, phase 1) | A sum type for the page kinds Google rewards, with Google's required fields as required parameters | Rich-result requirements: a missing required field does not compile. Stays the primary API. |
| `Schema.*` (generated) | 869 schema.org classes (776 types and 93 enumerations) and 1,425 properties from a pinned release, v30.1 | Any schema.org schema, with no misspelled property and no wrong value type. schema.org defines no required properties, so validity, not usefulness |

`PageKind` compiles down to the generated types, so there is one encoder; a page can also attach extra nodes for the long tail:

```swift
var venue = LocalBusiness()
venue.name = "Corner Records"                 // Text is String
var concert = MusicEvent()
concert.name = "Spring Concert"
concert.location = .place(venue)              // a LocalBusiness is accepted where a Place is expected
concert.eventStatus = .eventScheduled         // a generated enumeration

PageMeta(title: "Spring Concert", canonical: .event(id: "spring"),
         schema: .article(headline: "Spring Concert", published: announced),
         extraSchema: [concert])
```

**The shape that makes it cheap.** Each property's typed accessor is declared once, on a per-property protocol (`protocol HasHeadline` with `extension HasHeadline { var headline: String? }`); each type's protocol refines the protocols of its own properties, so types with several parents (45 of them, such as LocalBusiness, both an Organization and a Place) are accepted wherever either parent is expected; and each struct is an empty shell over an ordered dictionary. The obvious alternative, one struct per type with every inherited property stored on it, flattens into 57,680 stored properties and took 174 to 230 s per cold release build, with or without `Codable`; splitting it into eight domain modules only got it to 98 s.

| Shape (cold builds, MacBook Air M5, Swift 6.4, on AC) | Debug | Release | Source |
| --- | ---: | ---: | ---: |
| Empty package (baseline) | 2.0 s | 1.5 s | |
| Stored properties, synthesized `Codable` | 40 s | 191 s | 5.8 MB |
| Stored properties, encode-only | 24 s | 230 s | 6.4 MB |
| Stored properties, eight domain modules | 23 s | 98 s | 6.4 MB |
| **Per-property protocols over a dictionary (chosen)** | **10.6 s** | **21 s** | **0.74 MB** |
| The chosen shape, generated for one site's 30 types only | 4.9 s | 6.1 s | 0.15 MB |

Incremental rebuilds after editing only the site are 1 to 4 s in every shape, since the module is not rebuilt.

**Mapping.**

- **Unions.** A property that accepts several types gets an enum shared by range, such as `OrganizationOrPerson` with `.person(…)` and `.organization(…)`; 412 properties share 170 of them.
- **Data types** live under `Schema`: Text maps to `String`, URL to `Schema.URL`, Date and DateTime to ISO 8601 wrappers, Number to `Decimal`, Integer to `Int`, Boolean to `Bool`, and Quantity types to `Schema.Quantity`. String literals work for text, URLs and dates.
- **Enumerations** become Swift enums (515 members); an enumeration with no members in the vocabulary becomes an open `RawRepresentable` struct.
- **Superseded terms** (92) get `@available(*, deprecated, renamed:)`, so a vocabulary update shows up as compiler warnings; the module itself compiles with none.
- **Pending terms** are excluded, and the dictionary storage lets `PageKind` attach pending terms or Google-only extras without a schema change.
- **Encoding** goes through a small hand-written writer that puts `@type` first and escapes `<`. `JSONEncoder` was rejected: it does not escape `<`, so inline JSON-LD built on `Codable` would need a post-pass to stay safe from `</script>`.

**Before shipping.**

- **Repeated values.** schema.org allows several values for properties such as `image`, `sameAs` and `author`; the spike stored one. A one-or-many wrapper adds surface to each of the 1,425 accessors, which the chosen shape should absorb cheaply but was not measured.
- **Namespace.** The 1,425 `Has…` protocols are nested (`Schema.Has.Headline`), and names that collide with the standard library or Foundation (`Collection`, `Duration`, `Date`, `URL`, `Action`) stay behind `PageKind` for most users.
- **Linux.** It was timed only on macOS; a run in the `swift:6.4` image is still to do, though nothing in the shape is Apple-specific.
- **Validator.** Phase 1's `SchemaOrgValidator` checks a hand-written subset; generating its type and property table from the same pinned vocabulary covers all of schema.org and keeps it in step with the Swift types.
- **Pinned vocabulary.** The release file is stored in the repo by hash, and regenerating shows a diff, so updates are deliberate.
- **Subsets stay optional.** Generating only a site's declared types saves about 6 s debug and 15 s release, and its union names match the full module so site code stays source-compatible, but it is not the default.

## Ergonomic APIs

Beyond the built-ins, Skerry reuses the Apple tooling Swift developers already know and turns common web chores into typed declarations; each API below works without JavaScript. They were accepted on 2026-10-15; the Decisions table records later changes.

| Phase | API | Author writes | Framework emits |
| --- | --- | --- | --- |
| 1 | String Catalogs | `.xcstrings` files; `L10n.welcome(name:)` | Per-locale text with plural rules, `hreflang` via routes; a missing translation fails the build |
| 1 | Layout primitives | `Stack(.vertical, gap: .md)`, `Grid(columns: .adaptive(min: 240))` | Flexbox and `repeat(auto-fit, minmax(240px, 1fr))` with token spacing; a 1:1 CSS mapping, not a layout engine |
| 1 | Typed query parameters | `case search(q: String, page: Int = 1)` | Parsing and encoding; pages never read raw query strings |
| 1 | Typed cookies | `Cookie<Theme>("theme")` | `HttpOnly`, `SameSite=Lax` and `Secure` by default |
| 1 | Cache policy | `.cache(.public(maxAge: .minutes(5)))` on a page | The headers in Caching, overriding the defaults |
| 2 | Asset catalogs | `.xcassets` image and color sets | `Image` symbols; colors as CSS custom properties with `light-dark()`, so dark mode needs only the `color-scheme: light dark` declaration the base stylesheet emits (lightningcss's lowering of `light-dark()` also requires it) |
| 2 | Icons | `Icon(.search, label:)` or `Icon(.search, decorative: true)` | A hashed SVG sprite from open icon sets or local SVGs (see Icons); a label or decorative marker is required |
| 2 | Social cards | An SVG template component | A PNG rendered at build (for example with resvg), wired into `PageMeta` Open Graph tags |
| 3a | Typed form fields | `Form(for: SignupInput.self)` | Labels, input types and constraint attributes from the action's input type, validated again on the server |
| 3a | CSRF and origin checks | Nothing; built into `Form` | A token per form and an `Origin` check on every action |
| 3b | File uploads | `FileField` on the input type, with a size limit | Multipart parsing, limits, streaming to disk |
| Later | Small enhancers | `CopyButton`, `ShareButton`, `Time(_, style: .relative)`, `ConfirmSubmit`, `Dialog(trigger:)` | A working baseline, upgraded by roughly 1 KB of JS where JS adds anything |
| Later | Email | An `Email` built from the same components, typed as `.marketing(campaign:)` or `.transactional` | Inlined CSS and only elements mail clients render reliably; campaign tags, one-click unsubscribe and plain-text parts for marketing mail (Campaign links) |
| 4 | Build-time syntax highlighting | Fenced code in Markdown | Highlighted HTML, zero JS |
| 4 | Heading anchors and contents | Markdown headings | Anchor links and a table of contents |
| 4 | Pagination | `Paginated(collection, perPage: 10)` | `/blog/page/2` as route cases, with previous and next links |

Typed form fields must not use macros, since the server core has none (Decisions): field details come from property wrappers or a static field list. SF Symbols cannot ship on the web because of their license, so icons come from local SVGs or open icon sets (see Icons).

Left out on purpose: client-side search, which needs JS (a server search route is the baseline, and a static index can come later as an enhancer), and data tables sorted in the browser (sorting uses query-parameter links instead).

## Progressive enhancement and capability detection

The server decides per request whether the client is enhanced, defaults to baseline when unsure, and never removes functionality based on a guess.

| Situation | Signal | Why |
| --- | --- | --- |
| Form submit or action | Per-request header (the enhancer's `fetch` sends `X-Enhanced: 1`); plain form posts are navigations (`Sec-Fetch-Mode: navigate`) | Exact for that request, no stored state |
| Show or hide fallbacks on a cached page | `@media (scripting: none)` in CSS ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/scripting)), plus `<noscript>`; no inline script. A `no-js` class swap remains only for fallbacks that must react when scripts fail to load, since the media query reports whether scripting is enabled, not whether the page's script ran | Identical HTML for everyone, so it stays cacheable |
| Initial GET: trim island props and preloads | Optional `js=1` cookie as a hint | The only place a stored signal meaningfully helps |

**The cookie is a hint, not a gate.** It cannot help the first visit, forces `Vary: Cookie` (which fragments CDN caching), and can be stale when scripts are blocked or fail to load. So it may only omit redundant bytes, such as serialized island props and Wasm preloads for non-JS clients, or no-JS fallbacks for JS clients. It must hold no personal data, use a short expiry, and its consent implications should be checked per jurisdiction.

```swift
enum ClientMode { case baseline, enhanced }

extension RequestContext {
    var mode: ClientMode {
        if headers["X-Enhanced"] != nil { return .enhanced }   // authoritative, per request
        if cookies["js"] == "1" { return .enhanced }            // hint, GET only
        return .baseline                                        // default, safe
    }
}
```

## Forms and typed errors

Forms use Post/Redirect/Get with a typed error enum shared by the server and any client enhancer, so a missing error message is a compile error.

```
POST /subscribe   -> validate on server
  ok    -> 303 /subscribe/thanks
  error -> 303 /subscribe?error=invalidEmail
GET  /subscribe?error=invalidEmail -> server injects error text, field state, focus
```

```swift
enum SubscribeError: String, FormError {
    case invalidEmail, alreadySubscribed, rateLimited

    var message: String {   // exhaustive: every error has text (Decisions, "Form error text")
        switch self {
        case .invalidEmail:      "That doesn't look like an email address."
        case .alreadySubscribed: "You're already on the list."
        case .rateLimited:       "Too many attempts. Try again in a minute."
        }
    }
}

let subscribe = Action<SubscribeInput, SubscribeError> { input in /* ... */ }
```

Rules:

- **Allowlist the query value.** Decode `?error=` into the enum and ignore unknown values; never echo the raw string.
- **Carry codes, not data.** Submitted values stay out of the URL (logs, history, passwords). To preserve input, use a short-lived signed one-time flash cookie.
- **Announce and focus.** Render messages with `role="alert"`, link them with `aria-describedby`, set `aria-invalid`, and focus the first invalid field via fragment or `autofocus`.
- **Same handler, two responses.** Baseline requests get the redirect; enhanced requests (per the header above) get an HTML fragment carrying the same typed error.

**Static-friendly variant.** For cacheable form pages, redirect to a fragment (`/subscribe#error-invalidEmail`) with every message pre-rendered hidden and revealed by `:target`. This works without JS and without per-request server rendering, at the cost of the flash-cookie value preservation. The POST handler still needs a server.

### Spam and abuse

Every write path gets the same layered checks whether a person or a script sends it: free checks that need no JS, private tokens where the browser has them, adaptive proof of work when JS is available, and an optional vendor CAPTCHA for high-value targets. The framework verifies; what happens to a submission it cannot verify is the site owner's call.

```swift
Action<CommentInput, CommentFailure>(
    protection: .proofOfWork(.adaptive, noJS: .moderate(hold: holdComment))
)
```

1. **Always on, no JS.** A honeypot field, a minimum fill time and per-action rate limits. Failing one refuses the submission outright.
2. **Private tokens, with or without JS.** Safari's Private Access Tokens use the Privacy Pass `PrivateToken` HTTP authentication scheme (RFC 9577): the server answers with a `401` and `WWW-Authenticate: PrivateToken challenge=…, token-key=…`, and the operating system fetches a token from an attester and issuer and retries, with no script on the page. Cloudflare's Privacy Pass extension brings the same scheme to Chrome and Firefox. A valid token skips proof of work at every level. Verifying one is an RSA blind-signature check (RFC 9474) in the server target, through swift-crypto's `_CryptoExtras` (`_RSA.BlindSigning` with `RSABSSA_SHA384_PSS_Deterministic`, the variant token type 0x0002 uses, added in swift-crypto PR #232 in 2024; the first release containing it is to be confirmed), and the issuer (Cloudflare's or Fastly's public issuers, for example) is listed in the third-party registry. Prerendered pages cannot send a `401`, so a small endpoint on the form page issues the challenge and sets a short-lived signed cookie bound to that form; Apple's guidance says the challenge comes from the site's own server (with `origin_info`) and should not block the main page load, which points to a non-blocking subresource on the site's own origin, but no document says whether Safari answers a challenge on a subresource, so that is a spike before verification and trust is built ([Apple](https://developer.apple.com/news/?id=huqjyh7k)).
3. **Proof of work, when JS is available.** The server issues a stateless challenge (random salt, expiry, difficulty and action name, signed with an HMAC); prerendered pages fetch it from `/_pow/challenge?action=…`, since cached HTML cannot carry one. A same-origin Web Worker solves it from the form's first focus, usually before the person finishes typing, with WebCrypto's PBKDF2 (`deriveBits`), the ALTCHA v2 default, so the default solver needs no Wasm and no `'wasm-unsafe-eval'`. The solution travels in a hidden field with the ordinary form post, and the server checks signature, expiry, action, hash and single use before the handler runs.
4. **Private State Tokens, optional.** Chrome's JS API for issuer-signed tokens (`fetch(url, { privateToken: … })`, `document.hasPrivateToken(issuer)`) is a check a site can add with `.privateStateToken(issuers: [...])`. Chrome issues no tokens itself, so only visitors who already hold one from a trusted issuer benefit; Google kept the API when it retired most of Privacy Sandbox in October 2025, but only to maintain it ([Google](https://privacysandbox.google.com/blog/update-on-plans-for-privacy-sandbox-technologies)). When present, the form's script redeems it while proof of work runs.
5. **Vendor CAPTCHA, optional.** Turnstile or hCaptcha as `.direct` third-party presets.

| `noJS` setting | Without JS | When |
| --- | --- | --- |
| `.acceptWithChecks` (default) | Accepted after the always-on checks; a token is recorded but not needed | Most forms |
| `.moderate(hold:)` | A valid token is accepted as verified; otherwise the owner's function receives the submission as `Unverified` | Comments and other user-generated content |
| `.requireProof` | A valid token is accepted; otherwise refused with a page naming the alternative | Only through a named override with a reason, since it breaks the no-JS principle |

**Verified and unverified input.** A handler receives `Verified<Input>` for submissions that proved themselves (signed in, API key, private token or proof of work). Under `.moderate`, the rest go to the owner's function as `Unverified<Input>`, which is `Codable` so it can be stored. The framework does no storage, review queue or notifications: the owner stores it, sends it to a review tool, runs a classifier or drops it, and returns what the visitor sees. Publishing code takes `Verified<Input>`, which has no public initializer, so the only conversion is an explicit `unverified.approve(reason: .moderator(user.id))`, as searchable in review as `RawHTML(unsafe:)`. Every handler can also read `context.verification`, which says how a submission was verified, for logging and analytics.

```swift
func holdComment(_ input: Unverified<CommentInput>, context: ActionContext) async throws -> ActionResult {
    if input.trust.value >= 70 { return try await publish(input.approve(reason: .trustScore)) }
    try await context.db.insert(PendingComment(input))
    return .accepted(message: "Thanks, your comment is awaiting review.")
}
```

**`.requireProof` guardrails.** It still turns away JS-off visitors on Chrome, Firefox and Tor Browser, so:
- it needs a named override with a reason and an `otherwise:` alternative, such as an email address, a moderated form or signing in, which the refusal page shows with a `403`;
- it is a build error on unsubscribe (one-click unsubscribe, RFC 8058), account deletion, privacy and data requests, accessibility feedback and sign-out;
- signed-in users are exempt, since their session is already accountable;
- refusals are logged and countable, so a site can see whom it turns away.

**Trust score.** Every submission that passes the hard checks, verified or not, carries a `TrustScore`: a value from 0 to 100, the version of the rules that produced it, and the typed signals behind it, such as `.privateToken`, `.proofOfWork(difficulty:solveTime:)`, `.fillTime`, `.recentSubmissions(fromPrefix:within:)`, `.fetchMetadata(consistent:)` and `.priorFailures`.
- The rules are deterministic and documented, with weights a site can change; there is no machine learning.
- The framework scores only what the request shows. Judging content, such as link counts or spam phrases, belongs to the owner or a classifier, which can combine its result with the score.
- The version covers the whole check list, so a cutoff of 70 always refers to a known setup, and release notes say when the rules change.
- It is computed per request from data the checks already use and never stored as a profile, so it stays essential security processing that needs no consent.

**Checks are adjustable and addable.** The built-in checks conform to a public `SubmissionCheck` protocol, and a site can tune them, add its own, or change the list per action.

```swift
let site = Site(protection: .checks([
    .honeypot,
    .fillTime(minimum: .seconds(3)),
    .rateLimit(5, per: .minutes(10), by: .ipPrefix),
    .proofOfWork(.adaptive),
    .privateToken(issuers: [.cloudflare]),
    IPReputationCheck(provider: .abuseIPDB(Env.abuseKey)),       // the site's own
]))

Action<CommentInput, CommentFailure>(protection: .inherit.adding(LinkCountCheck(max: 3)))
```

- **Stages.** A `.challenge` check runs when a proof-of-work challenge is issued and can raise its difficulty; a `.submit` check runs on the post and can adjust the score or fail the submission.
- **Typed signals.** A custom check declares its own `Codable` signal, such as `IPReputation(abuseConfidence: 87)`, so the score's breakdown stays readable.
- **Failures.** A check that calls a service needs a timeout and a declared `onError`, `.neutral` by default, so an outage never blocks every form. Cheap checks run first, and a service is called only when they have not decided.
- **Weakening is an override.** Parameters can be loosened, but removing the honeypot or rate limits, or setting a value below its floor such as a zero fill time, takes a named override with a reason (principle 8).
- **Third parties are declared.** A check that sends visitor data such as the IP address elsewhere lists the origin, so it appears in the privacy report and the consent registry, and the build decides whether it is still essential processing.
- **Testable.** `SkerryTesting` runs one check or the whole list against a made-up request and asserts which side of a cutoff it lands on.

**Proof-of-work difficulty.** Difficulty has two settings: how many guesses a solution takes on average, which is free to verify, and what each guess costs (PBKDF2 iterations in ALTCHA v2), which also slows the server's check. Sites choose named levels defined by time on a reference low-end phone, re-measured each release, not raw numbers:

```swift
.proofOfWork(.adaptive(
    normal: .low,          // about 0.3 s on the reference phone
    suspicious: .medium,   // about 1.5 s
    hostile: .high,        // about 4 s, the ceiling
    above: .moderate       // past the ceiling, hand off instead of making people wait
))
// or .fixed(.medium), or .custom(expectedHashes: 2_000_000, iterations: 1)
```

- **The checks pick the level.** Challenge-stage checks, such as a burst from one IP range, earlier honeypot hits or a low score, raise it before the challenge goes out; normal visitors see `.low`.
- **A ceiling, not a wall.** No level asks for more than a few seconds; past it, the action hands off to `.moderate` or `.requireProof`.
- **Even waits.** Solve time for one puzzle varies a lot, and a 1 s average sometimes takes 3 to 4 s. `.medium` and `.high` split the work into several smaller puzzles with the same total, which keeps waits close to the stated time, as long as the format stays ALTCHA-compatible.
- **Memory-hard, opt-in.** Argon2id or scrypt narrows the advantage GPUs have over phones. ALTCHA's v2 library lists both (`SCRYPT`, `ARGON2ID` with a memory cost), though widget support is unconfirmed. WebCrypto has neither, so the solver becomes a Wasm module, which adds `'wasm-unsafe-eval'` to the CSP of pages with that form, and verification is slower, so it is not the default.

- **A cost, not a wall.** Senders with servers or GPUs compute far faster than cheap phones, so proof of work deters cheap mass spam while rate limits and adaptive difficulty handle determined attackers. Battery cost is another reason normal difficulty stays tiny.
- **Actions only.** Content pages are never behind proof of work or tokens, which would lock out no-JS visitors, crawlers and agents (People and programs). Programs with API keys skip both and are limited per key.
- **Replay.** Used solutions and redeemed tokens sit in a replay cache until they expire; with several server instances it needs shared storage, and binding solutions to the CSRF token narrows the window.
- **Accessibility and privacy.** No puzzle. If someone has to wait, a polite live region says "Verifying…", with an estimate ("about 3 seconds") above about a second. Proof of work sets no cookies and involves no third party, so it is essential security processing and needs no consent; token issuers and any third-party checks are listed in the privacy report.
- **Prior art.** ALTCHA is an MIT-licensed proof-of-work CAPTCHA with a versioned protocol and server libraries in many languages. The challenge format targets its protocol version 2 (HMAC-signed challenges, PBKDF2/SHA-256 by default), so sites can reuse its widget and libraries; Skerry uses proof of work only, without ALTCHA's image or audio code-challenge fallback.

## Live updates

Live data is the one feature that genuinely needs JavaScript, so it is a thin enhancement over a page that is already complete.

- **Baseline.** The page is correct on load; optional polling is `<meta http-equiv="refresh">` inside `<noscript>`.
- **Enhancement.** A roughly 1 KB enhancer opens an `EventSource` and swaps streamed HTML fragments into elements by id. Authors declare it as `Live(.comments(post.id))`.
- **One template.** The server renders streamed fragments with the same Swift components as the initial page, so there is no second client-side template to keep in sync.
- **Initial streaming.** Chunked, suspense-style HTML streaming for slow sections works without JS on first load.

HTML has no declarative SSE, so there is no JS-free equivalent of the enhancement; the baseline simply stays valid without it.

**Safe insertion.** The enhancer inserts each fragment with `setHTML()` from the HTML Sanitizer API ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/Element/setHTML)), which always strips `script`, `iframe`, `embed`, `object`, SVG `use` and event-handler attributes. A fragment that carries unescaped user content still cannot run script, and because `setHTML()` always sanitizes, it needs no Trusted Types policy. Browsers below the floor fall back to `innerHTML` under the framework's Trusted Types policy (Security headers).

### Skeletons and streaming

Prerendered pages are complete, so skeletons are for content that arrives late: slow sections of on-demand routes, islands before they mount, and live updates.

```swift
Deferred {
    try await RecommendationsSection(for: user)     // slow: streamed when ready
} placeholder: {
    RecommendationsSection.preview.redacted()       // a skeleton made from the real component
}
```

- **`.redacted()` builds the skeleton from the real component,** like SwiftUI's `.redacted(reason: .placeholder)`: text becomes bars with the same line count, images become boxes with the right aspect ratio, and the layout is the same, so nothing shifts when the content arrives and there is no second skeleton to keep in sync.
- **Streaming without JS.** The placeholder goes out in the first chunk and the content later in the same response, put in place with declarative shadow DOM slots, so no script is needed; browsers below the floor get the content at its natural position.
- **Islands** show their server-rendered HTML, or a redacted version, until they mount.
- **Accessibility.** The region carries `aria-busy="true"` while loading, the skeleton is hidden from assistive technology, the shimmer stops under reduced motion, and skeletons keep their outlines in forced colors.

### WebSockets

SSE stays the default for pushing updates to a page. WebSockets are for traffic in both directions, such as chat, collaborative editing and games, and they are typed end to end: the server, islands and Swift apps use the same `Codable` message enums from the shared module, so a changed message breaks the build, not production.

```swift
// Shared module: used by the server, islands and an iOS app
enum ChatClient: Codable { case send(String), typing }
enum ChatServer: Codable { case message(Message), presence([User]) }

// routes.manifest:  chat  /chat/socket   (a socket route, because its handler is a Socket)
struct ChatSocket: Socket {
    func connected(_ socket: TypedSocket<ChatClient, ChatServer>, in context: RequestContext<Route>) async throws {
        for try await message in socket.inbound { … }
    }
}
```

- **Built on Hummingbird's WebSocket support** (`HummingbirdWebSocket`); Skerry adds the typing and the policy. As with pages, the handler's protocol (`Socket`) decides the route's kind, so the manifest needs no option.
- **Security by default.** CORS does not apply to WebSockets, so the upgrade checks `Origin` against the site's origins, which stops another site from opening a socket with a visitor's cookies. The session comes from the CSRF policy's auth scheme (CSRF for shared web and app actions), the endpoint is added to CSP `connect-src`, and messages have size and rate limits.
- **No JS-free fallback**, so sockets are used only from islands and enhancers, and the page must work without them, as with live updates.
- **Deployment targets decide.** Most serverless functions cannot hold a socket open, Vercel's and Netlify's included, so a socket route fails the build for those targets instead of failing at runtime.

## Client islands

Swift islands are opt-in WebAssembly modules mounted by a small JavaScript loader; they are never the default, and plain scripts remain first-class.

| Piece | Approach |
| --- | --- |
| Loader and directives (`load`, `idle`, `visible`, `media`) | Roughly 1-2 KB of plain JS; the triggers are DOM observers, so reimplementing them in Wasm gains nothing |
| Client components | Swift compiled to `wasm32` with the Swift SDK for WebAssembly, Embedded Swift only; standard Swift Wasm is about 1 MB and too large per page |
| UI layer | Thin JavaScriptKit islands by default (about 20 KB brotli); ElementaryUI (SwiftUI-inspired, Embedded Swift, JavaScriptKit runtime) is opt-in for stateful UI and paid once per site (about 70 to 80 KB); Tokamak was dropped: it implements a basic SwiftUI subset and appears unmaintained |
| DOM and Web APIs | JavaScriptKit, pinned to exactly 0.59.0 (the version ElementaryUI accepts), for interop; BridgeJS stays experimental until it stabilizes; WebAPIKit is skipped (last commit Jan 2026, no Embedded Swift support, one roughly 1 MB generated DOM file) |
| View transitions | CSS cross-document transitions; Astro's client router is plain browser JS and can ship unchanged if needed |
| Props | One shared props struct in the shared module, sent to the island as flat string attributes; the build plugin generates the hand-written decoder, since `Codable` is unavailable under Embedded Swift |

**Hydration contract.** The server emits HTML plus serialized props; the loader passes them to an exported entry point generated by the build plugin. ElementaryUI has no hydration: it mounts a fresh view tree and appends it to the container's existing children, so server HTML is never adopted. Islands are therefore custom elements (the @CustomElement macro) that replace a server-rendered placeholder, one Wasm module serving every island, with props passed as string attributes.

**Islands in forms and in server HTML.** Because islands are custom elements, `ElementInternals` ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/ElementInternals)) lets them take part in plain HTML forms: a Wasm-powered input submits its value with an ordinary form post, so the form still works if the island never loads. Declarative shadow DOM (`<template shadowrootmode>`, [MDN](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/template)) lets the server render an island's internal markup and styles with no JS, which narrows the gap left by ElementaryUI having no hydration. Islands can also expose states such as `:state(playing)` for author CSS.

**Island constraints (sizes measured; runtime cost still open):**

- Islands use Embedded Swift because standard Swift Wasm is about 1 MB; Embedded Swift restricts reflection, existentials and `Codable`.
- Islands cannot be compiled separately without repeating the runtime, so they ship in tiered bundles (Island modules).
- Every DOM call crosses the JS/Wasm boundary, so chatty UIs may be slower than plain JS; this is not yet measured, so the phase 5 gate times mount in a real browser.
- ElementaryUI cannot hydrate server-rendered DOM; it only mounts a fresh tree (verified in source). Bundle sizes were measured on 2026-10-15 (table below); the stack is pinned to Swift 6.4.1 and JavaScriptKit 0.59.0, with BridgeJS still experimental, so expect churn.

**Measured island sizes (bytes).** Swift 6.4.1 from swift.org, wasm-opt 132, `wasm-opt -Oz` with debug stripped; a click-counter island, size only, not run in a browser.

| Variant | wasm-opt -Oz + strip | gzip -9 | brotli -q11 |
| --- | --- | --- | --- |
| JavaScriptKit only, Embedded | 50,724 | 22,856 | 19,364 |
| JavaScriptKit only, standard | 3,800,291 | 1,384,124 | 1,025,351 |
| ElementaryUI, Embedded | 248,124 | 102,958 | 80,846 |
| ElementaryUI, Embedded, `-Osize` | 188,323 | 82,818 | 68,510 |
| Codable props, Embedded | build fails |  |  |
| Hand-decoded props struct, Embedded | 52,117 | 23,457 | 19,898 |
| Codable via `JSValueDecoder`, standard | 3,803,440 | 1,386,137 | 1,025,822 |

Embedded Swift makes islands viable for a content-first site: a thin JavaScriptKit island is about 20 KB brotli, a full ElementaryUI island about 70 to 80 KB, while standard Swift Wasm is about 1 MB before any app code and is not acceptable per page. Consequences for the design:

- **Islands are written in the Embedded subset.** `Codable` is a compile error there (`'Codable' is unavailable in embedded Swift`), so props are decoded by hand from JS values or JSON; the hand-decoded path costs about 1.4 KB over the minimum.
- **One whole-program build.** Each separately compiled island would repeat the 20 to 80 KB floor, so all islands compile as one program; how islands are grouped into downloadable bundles is Island modules, below.
- **Build cost.** Cold builds took 4 to 6 minutes each, mostly compiling swift-syntax for macros, and the package path must contain no spaces for SwiftPM's `--toolset` option.

### Island modules

Islands ship as tiered bundles: one thin JavaScriptKit module and one ElementaryUI module, so pages with only thin islands never pay for ElementaryUI. A spike on 2026-10-16 showed that splitting one build into a shared core plus per-island modules works mechanically but does not pay off ([wasm-split-spike/RESULTS.md](wasm-split-spike/RESULTS.md)).

**Tiered bundles.**

- **Two tiers by default.** The thin tier holds every JavaScriptKit-only island and the full tier the ElementaryUI islands. Each tier is one whole-program Embedded Swift build, so generics stay specialized and dead code is removed per tier.
- **Island-set bundles when they pay.** The build can emit an extra bundle for a set of islands that saves a configurable share over its tier (for example 30%), with a cap on the count to keep builds bounded.
- **Marginal cost per island.** The build reports what each island adds to its tier. One island using `String` comparison or case mapping pulls in Swift's Unicode tables, about 31 KB brotli: the spike's thin tier was 19.4 KB with only the counter and 55.1 KB once the filter island joined. When one island drags in data like that, the build can move it into its own thin bundle.
- **Background fetch.** When a page uses a smaller bundle and other pages need a larger one, the loader fetches the larger one at idle and low priority for the next page; nothing is swapped mid-page, since navigations reload. With Compression Dictionary Transport, the smaller bundle is sent with `Use-As-Dictionary` matching the larger one, so the larger one arrives as a delta.
- **Known cost.** A page using both tiers loads two runtimes (145.3 KB brotli in the spike, against 127.1 KB for one module holding everything), so the build lists such pages.

Measured page bytes from the spike (Wasm only, brotli, KB = 1,000 bytes; islands: a counter, a list filter and an ElementaryUI todo list):

| Page, first visit | Single module | Tiered bundles | Split, sound assignment | Floor |
| --- | ---: | ---: | ---: | ---: |
| Counter only | 127.1 | 55.1 | 110.6 | 19.4 |
| Filter only | 127.1 | 55.1 | 121.1 | |
| ElementaryUI only | 127.1 | 90.2 | 120.2 | |
| All three | 127.1 | 145.3 | 133.0 | |

**Why the split was dropped.**

1. **Indirect dispatch keeps code in core.** With sound assignment, 67.5% of code bytes were reachable only through the function table (witness tables, vtables, stored closures) and stayed in core; only 20.4% moved into island modules. A one-island page saved 13% over the single module, and a page with all three islands grew 5%.
2. **The version that helped is not sound.** Assigning ElementaryUI's dependency modules wholesale to its island got a counter page to 55.7 KB, but only by asserting ownership the binary cannot prove; doing that safely needs a new reference-graph analysis from linker relocations.
3. **Data is never split.** `wasm-split` moves functions only, so core carries every island's data, including the Unicode tables.
4. **Tiered bundles match or beat it** where it matters, with no new tooling.

`wasm-split` itself handled the Swift output: every module validated, and all 24 headless-Chrome runs mounted and responded. The split stays on the watch list in case data splitting or a sound table analysis appears.

**Ruled out earlier.** Separately compiled islands linked in the browser: Embedded Swift specializes every generic with the whole program visible, so each island would carry its own copies of the runtime's generics, and a runtime module serving arbitrary islands would have to export everything, losing dead-code elimination.

**The page and loader.** The server emits a preload for the page's bundle, the manifest as a JSON data block (no CSP exception) and the hashed loader script. The loader compiles the bundle with `WebAssembly.compileStreaming`, checks its integrity hash through `fetch`, instantiates it with the JavaScriptKit imports, and mounts each island through its `island_<name>_mount` export, using the `load`, `idle` and `visible` triggers. Deploys keep the previous build's files, so cached pages that reference old hashes keep working.

**Toolchain findings from the spike.**

- **JavaScriptKit pin.** Every ElementaryUI release, including 0.8.0, requires JavaScriptKit 0.59.x, so the pin is exactly 0.59.0 until ElementaryUI accepts 0.60 (Decisions).
- **Unicode tables.** Islands that use `String` comparison or case mapping need `-Xlinker -lswiftUnicodeDataTables` in the toolset; the linker drops the tables when no island uses them.
- **Cold build.** 4.4 minutes with an empty build cache, mostly swift-syntax for ElementaryUI's macros; relinks take 2 to 25 seconds.

**Platform features to watch for islands.** Each helps only once the Swift toolchain or JavaScriptKit emits it:

- **JS Promise Integration** (`WebAssembly.Suspending`, [MDN](https://developer.mozilla.org/en-US/docs/WebAssembly/Reference/JavaScript_interface/Suspending); on in Firefox 153): Swift code could await async JS such as `fetch` directly.
- **JS string built-ins** ([MDN](https://developer.mozilla.org/en-US/docs/WebAssembly/Guides/JavaScript_builtins)): cheaper strings across the Swift and JS boundary, the main cost of chatty DOM code.
- **Compact import section** (Firefox 155): smaller modules when they import many JS functions, as JavaScriptKit and BridgeJS do.

The phase 5 gate also measures main-thread cost with the Long Animation Frames API ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/PerformanceLongAnimationFrameTiming), experimental), beside bundle size and mount time.

The web-API surface should be reachable through three layers: raw `JSObject`, generated bindings (BridgeJS, once stable), and a typed HTML DSL, with a generic `.attr`/`.on`/`.property` escape hatch plus namespaced (SVG, MathML) and custom-element support.

## CSS strategy

CSS stays real CSS: a Swift DSL covering all of CSS adds the least value of any layer here, so styles are authored as CSS and processed by native tools. A small set of Swift calls, with raw CSS beside them, covers styles that belong with a component.

- **Authoring.** Plain CSS next to components, with scoping done by the framework (a generated attribute and rewritten selectors, as Astro does).
- **Styles from Swift.** `Style("card") { Padding(.rem(1)); RawCSS("&:hover { color: red }") }`, applied with `.style(card)`, is a named class in the generated stylesheet, never a `style` attribute. Typed calls cover common declarations (padding, margin, gap, corner radius, border, colors, font size and weight); `RawCSS` covers everything else, so the typed set does not have to grow to match CSS. `RawCSS` takes only text written in the source, and unbalanced braces, comments or quotes are rejected, so it cannot spill out of its rule. The rules sit in `@layer skerry.styles`, above the layout classes and below the site's own CSS. Two different styles with one name on a page fail the build, and styles on one element apply in name order, not the order they are chained.
- **Processing.** Shell out to the lightningcss binary for nesting, prefixes and minification. Styles from Swift go through it too when the site processes its stylesheets; without that, raw CSS is sent as written.
- **Design tokens (later).** Styles take lengths, hex colors and custom property names; typed tokens are not designed yet.

**Native cascade tools.** Framework CSS sits in a low-priority `@layer` ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@layer)), so author CSS always wins without specificity fights. Components respond to their own width through container queries ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Guides/Containment/Container_queries)), which the layout primitives use. Scoping uses native `@scope` ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@scope); on by default in Firefox 146) once the browser floor includes it, and the generated-attribute rewriting from `css_scoping.rs` below it.

Interactivity that is presentation state should be CSS, preferring elements with built-in semantics.

| Need | Mechanism |
| --- | --- |
| Disclosure, accordion | `<details>` (the `name` attribute groups exclusive sets) |
| Modal, menu, popover | `<dialog>`, `popover` attribute, closedby for light dismiss |
| Inline validation styling | Constraint attributes plus `:user-invalid` |
| State-dependent display | `:has()`, `:checked`, `:target`, `:placeholder-shown` |
| Transitions | `@starting-style`, cross-document view transitions |

The checkbox hack is a last resort because it has weaker accessibility than `details`, `dialog` and `popover`. Support for `popover`, `:user-invalid` and invoker commands is checked against the browser floor at build (see Browser support floor). Client-side constraints are UX hints only; the server stays the source of truth.

### Layout primitives

Layout is where the web feels most foreign to SwiftUI developers, so the primitives borrow SwiftUI's vocabulary where the idea really matches and generate plain flexbox and grid underneath, with readable CSS that browser devtools' flex and grid overlays can show.

| SwiftUI | Skerry | CSS |
| --- | --- | --- |
| `HStack(spacing: 12)`, `VStack` | `Stack(.horizontal, spacing: 12)`, `Stack(.vertical)` | `display: flex`, `flex-direction`, `gap` |
| `alignment:` | `Stack(.horizontal, alignment: .center)` | `align-items` |
| `Spacer()` | `Spacer()` | an element with `flex-grow: 1` |
| `LazyVGrid` with `GridItem(.adaptive(minimum: 200))` | `Grid(columns: .adaptive(minimum: .px(200)))` | `grid-template-columns: repeat(auto-fill, minmax(200px, 1fr))` |
| `GridItem(.fixed)`, `.flexible(minimum:maximum:)` | `.fixed(…)`, `.flexible(min:max:)` | fixed tracks and `minmax(…)` |
| `ZStack` | `Overlay { … }` | a grid with every child in one cell, which still grows to fit its content |
| `.frame(maxWidth: .infinity)` | `.frame(maxWidth: .fill)` | `width: 100%`, or `flex: 1` in a stack |
| `.padding()`, `.leading`, `.trailing` | the same names | logical properties such as `padding-inline-start`, so right-to-left text flips |
| `ScrollView(.horizontal)` | `ScrollView(.horizontal, snap: .start)` | `overflow-x` with scroll snapping |
| `.safeAreaPadding` | `.safeAreaPadding()` | `env(safe-area-inset-*)` |

- **Honest differences.** CSS has no size negotiation: it sizes from content and wraps text and flex items by default, which causes most surprises, so the guide explains it first. Responsiveness uses container queries rather than size classes: `Stack(.horizontal).collapse(below: .px(480))` generates one, responding to the space the component has. `GeometryReader` has no equivalent; container query units (`cqi`) cover most uses.
- **Styles go through the stylesheet.** The primitives emit classes into the generated stylesheet, never inline `style` attributes, which the CSP's `style-src` would block; the build rejects an inline `style` attribute that the page's policy would block, instead of leaving it to fail in the browser.
- **Reflow check.** Each page is checked at 320 px wide, and horizontal scrolling there is a WCAG 1.4.10 (AA) warning.
- **A "Layout for SwiftUI developers" guide** shows the same screen built both ways, and the dev toolbar can turn on the browser's flex and grid overlays for a selected component. Raw CSS remains available for anything the primitives do not cover (CSS strategy).

## Browser support floor

One setting names the oldest browsers that get the full experience, and the build applies it everywhere: lightningcss lowers CSS syntax, Baseline data from the web-features project decides what each component may use, and below the floor pages still work because the baseline is plain HTML.

```swift
let site = Site(
    browsers: .baseline(.widelyAvailable)  // the default
    // or .baseline(2023), or .browserslist("defaults, not dead")
)
```

**The unit is Baseline, not browser versions.** Baseline is the cross-browser support status published by the W3C WebDX Community Group: a feature is newly available once every major browser ships it and widely available 30 months later. A Baseline year or status is easier to reason about than a version list, and a browserslist query is accepted for teams that already have one.

**Two tools, two jobs.** lightningcss can lower CSS syntax to the floor, but it cannot add features browsers lack, so a second check covers those:

1. **lightningcss** gets the floor as its targets and handles syntax: nesting, `light-dark()`, modern color functions, media query ranges and vendor prefixes.
2. **A vendored snapshot of web-features data**, updated each framework release, is checked against every feature a component declares it uses, such as `popover` for `Dialog(trigger:)`. Each declared feature is marked as an enhancement or required, which sets what happens below the floor.

| Feature | Used by | Below the floor |
| --- | --- | --- |
| Modern CSS syntax | Author and framework CSS | Lowered by lightningcss |
| `popover` | `Dialog(trigger:)`, menus | Falls back to `<details>` markup |
| Invoker commands | `Dialog(trigger:)` | A tiny shim script is added |
| `:has()`, `@starting-style` | Framework CSS | Cannot be lowered: framework components avoid them unless the floor has them |
| Cross-document view transitions | `Page(transition:)` | Enhancement only: skipped |
| Speculation rules | `Link(to:)` prefetch | Enhancement only: skipped |
| AVIF and WebP | `Image` | Always behind a JPEG or PNG fallback in `<picture>`, whatever the floor |
| Wasm features | Islands | Islands have their own minimum (below); under it the island does not mount and the server-rendered HTML stays |
| Modern JavaScript | Author scripts | Lowered by esbuild with targets from the floor, added only when a site has author scripts |
| `setHTML()` | Live updates | Falls back to innerHTML under the framework's Trusted Types policy |
| Customizable select | `Select` | The native select, with its parts unstyled |
| `closedby` | `Dialog` | Esc and the close button still work; click-outside dismissal is lost |
| `Integrity-Policy`, `No-Vary-Search` | Headers | Ignored by browsers that do not know them; nothing breaks |
| Compression dictionaries | Wasm and CSS assets | Ordinary Brotli or gzip |

**Islands have their own minimum.** The site floor has no lower limit for HTML and CSS: lightningcss lowers to any target, and below the floor pages are plain HTML. WebAssembly is different. Its first release (2017: Chrome 57, Firefox 52, Safari 11, Edge 16) lacks features that recent LLVM enables by default, such as sign extension, bulk memory and reference types, and Safari gained several only around version 15, so islands as built need roughly 2021-era browsers.
- **The island minimum is separate from the site floor.** By default it is what the compiler emits; `.wasm(.mvp)` lowers to the first release once a phase 5 spike shows it works (`wasm-opt` can lower some features, but Embedded Swift's prebuilt standard library would also need rebuilding). A site floor below the island minimum is a warning, not an error.
- **The loader checks before mounting.** It runs `WebAssembly.validate` on a tiny module that uses the required features; if that fails, the island does not mount and the server-rendered HTML stays.
- **Older floors pull in more.** Below Baseline widely available, esbuild lowers the framework's own JavaScript, and a floor before module scripts (Safari 11.1, Firefox 60) gets a non-module build of the loader.
- `swift package skerry browsers` shows both: the site floor and the island minimum.

Framework-owned JavaScript (the loader, enhancers) is written to Baseline widely available and needs no build step. Author CSS gets lowering but no feature check, since lightningcss's CLI cannot report unsupported features; a Baseline lint can run in CI. `swift package skerry browsers` prints the floor as browser versions and lists every feature in use with its status. Tests in Playwright cover only current browser engines, so floor versions need a device cloud or manual checks.

lightningcss's targets and lowering, its lack of a CLI feature report, and the Baseline definitions were confirmed against the lightningcss docs and the web-features project on 2026-10-16. lightningcss lowers `color-mix()` and relative colors only when no variables are involved, and its custom-media support is a draft feature behind `--custom-media`.

## HTML element tiers

Elements that affect accessibility, SEO or performance get first-class APIs with required parameters; structural and rare elements get a generic wrapper; obsolete ones are not exposed.

| Tier | Elements | Treatment |
| --- | --- | --- |
| 1. First-class | `html`/`head`/`body`/`title`/`meta`/`link` (owned by `Page`); `header`, `nav`, `main`, `footer`, `aside`, `section`, `article`; `h1`-`h6` (level derived from nesting); `p`, lists, `blockquote`, `figure`, `pre`/`code`; `a`, `em`, `strong`, `time`, `abbr`; `img`, `picture`, `video`, `audio`; form controls and `label`; `table` family with `scope`; `details`, `dialog`; `script`, `noscript`, `template` | Typed API, required attributes, content-model checks |
| 2. Generic wrapper | `div`, `span`, `dl`, `address`, `cite`, `q`, `svg`, `math`, `canvas`, `iframe` (with `sandbox`, `title` defaults), `slot`, custom elements | `Element("tag")` with typed attributes, generated from spec data |
| 3. Not exposed | `font`, `center`, `big`, `marquee`, `frame`; presentational `b`/`i`/`u`; layout tables; `onclick` divs standing in for buttons | Offer `Button`, `Link`, `Strong`, `Emphasis` instead |

The type system should encode the content rules HTML has but never enforces: `li` only inside `ul`/`ol`, no `a` inside `a`, void elements have no children, `img` requires `alt`, `input` requires an associated label, and `a` requires an `href` (otherwise it should be a `button`).

The plan is roughly 30-40 hand-designed Tier 1 elements, with the long tail generated from the HTML spec.

**Keeping Tier 3 out.** Site code imports `Skerry`, which re-exports only a curated set of Elementary elements, so `HTMLRaw` and Tier 3 tags such as `b`, `i`, `u` and `s` are not in scope. A file that imports `Elementary` directly can still reach them, so the build plugin fails the build at any `import Elementary` (including scoped imports such as `import struct Elementary.HTMLRaw`) unless the file is listed in the target's `EscapeHatches.txt` with a reason; an entry without a reason is an error, and a stale entry a warning. Sites that enable `MemberImportVisibility` need an explicit `import Elementary` for modifiers such as `.attributes(…)`.

**Escaping details.** Attribute values escape `&` and `"`, which is safe inside quoted attributes per the HTML spec; `<` is left as is there. The JSON-LD block also escapes `<`, `>`, `&`, U+2028 and U+2029.

**Select and dialog.** `Select` emits a customizable select: a `<button>` holding `<selectedcontent>` inside `<select>` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/selectedcontent)), so every part can be styled with no JS once the CSS opts in, and browsers without support show the native select. `Dialog` sets `closedby` ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/HTMLDialogElement/closedBy)): `any` for light dismiss, `closerequest` for Esc and other platform close actions only, or `none` when only a button may close it, so dismissal is declared in markup instead of scripted.

## Accessibility

Most accessibility failures are missing names, wrong ARIA and colors that break in high-contrast modes, so the framework makes them inexpressible or build failures: native semantics first, ARIA generated from typed relationships, and color tokens that already know the extreme display modes.

### Generated ARIA

| By hand today | Skerry |
| --- | --- |
| `aria-labelledby="hdr-3"` with string ids | Typed references such as `Region(labelledBy: heading)`; ids are generated, unique and cannot dangle |
| `role="button"` on a `div` | Not expressible (Tier 3); roles are an enum limited to those valid for the element |
| `aria-*` values as free strings | Typed per role from ARIA-in-HTML data; invalid combinations fail to compile |
| `aria-current="page"` forgotten | `Link(to:)` adds it when the route matches the current page |
| `aria-expanded` synced by JS | Native `<details>`, `popover` and `commandfor` carry the state; no ARIA written |
| Live regions wired by hand | `Announce(.polite) { … }` emits `role="status"` |
| Skip link, landmarks, `lang` forgotten | `Page` emits them; text from another locale's String Catalog gets its own `lang` |
| Missing names | Required by type: `alt`, icon labels, table `caption`, a label for every form field |

### Forced colors

In forced-colors mode ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/forced-colors)) the browser replaces colors with system colors and drops backgrounds and shadows, so every semantic color token maps to a system color once and authors who use tokens get support for free:

```css
@media (forced-colors: active) {
  :root {
    --color-surface: Canvas;          --color-text: CanvasText;
    --color-link: LinkText;           --color-accent: Highlight;
    --color-on-accent: HighlightText; --color-disabled: GrayText;
    --color-border: ButtonBorder;
  }
}
```

- **Components keep their outlines.** Buttons, cards, inputs and popovers carry a transparent border that forced colors makes visible; focus uses `outline`, never only `box-shadow`; icons use `currentColor`.
- **Opting out is explicit.** `forced-color-adjust: none` ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/Properties/forced-color-adjust)) only through a typed `.preservesColors()` for logos, swatches and charts.
- **A lint for author CSS** flags focus styles made only of `box-shadow`, meaning carried only by `background-image`, and states shown by color alone.

### The other extremes

| Need | What the framework does |
| --- | --- |
| More contrast | Asset-catalog High Contrast color variants map to `prefers-contrast: more` ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/prefers-contrast)) |
| Contrast checks | Every text and background token pair is measured in light, dark and high contrast, under the severity policy below; `contrast-color()` can suggest a passing color |
| Reduced motion | Framework transitions, view transitions and enhancer animations stop under `prefers-reduced-motion` ([MDN](https://developer.mozilla.org/en-US/docs/Web/CSS/Reference/At-rules/@media/prefers-reduced-motion)); a `--motion` token lets author CSS follow |
| Reduced transparency | Translucent surface tokens get a solid variant |
| Zoom and reflow to 400% | `rem` tokens and reflowing layout primitives; `PageMeta` cannot express `user-scalable=no` or `maximum-scale` |
| Text spacing | A lint flags fixed heights on text containers |
| Target size (WCAG 2.2) | Icon-only controls get a 24 by 24 px minimum hit area from tokens |
| Focus not obscured (WCAG 2.2) | `scroll-padding-top` generated from the sticky header's height |
| Captions | `Video` requires captions, or an explicit `.noSpeech` |
| Keyboard | No positive `tabindex`; native dialogs; `inert` behind modals |

### Severity policy

WCAG Level A failures stop the build, AA failures warn, and AAA checks are off unless enabled, with narrow overrides that expire.

| Level | Default | Configurable to |
| --- | --- | --- |
| A | Error | Overridable per criterion only, with a reason |
| AA | Warning | Error, through the `.strict` preset for sites with legal duties (the European Accessibility Act builds on AA) |
| AAA | Off | Warning or error, per criterion or for the whole level |

```swift
Site(accessibility: .init(
    wcag: .v2_2,
    severity: [.a: .error, .aa: .warning, .aaa: .off],
    contrastFloor: 3.0,
    overrides: [
        .criterion("1.4.3", on: .route(.legacyPromo), severity: .warning,
                   reason: "Partner banner, replaced next release", until: "2027-03-31"),
    ]
))
```

- **Contrast follows the levels.** 1.4.3 and 1.4.11 are AA, so a failing pair warns, except below the `contrastFloor` of 3:1, where a pair fails every contrast criterion and errors whatever the level. Setting `contrastFloor: nil` makes contrast purely level-based.
- **Overrides are narrow.** Each names a criterion, a scope (site, route or component) and a reason, and can expire, after which it errors again; switching a whole level off is not expressible.
- **Compile-time rules are not config.** Rules already enforced by types, such as `alt` and labels, are relaxed only in code (`Image(decorative: true)`); config reaches build-time checks only.
- **Baseline file for existing sites.** The first run can write `accessibility-baseline.json`; violations listed there warn and only new ones error, so teams adopt the framework without fixing everything first.
- **Dev versus build.** The dev server shows errors in an overlay and keeps reloading; `build` and CI fail on errors; warnings never block.
- **WCAG version.** 2.2 by default; 2.1 matches EN 301 549 exactly.

### Proving it

- **CI matrix.** axe-core (Decisions) runs in default, dark, forced colors, reduced motion and 400% zoom; Playwright emulates the media features.
- **Accessibility-tree snapshots.** Playwright's ARIA snapshots record what a screen reader gets, so regressions show as diffs.
- **Static checks without a browser.** `SkerryTesting` checks heading order, landmarks, names on every control and duplicate ids.
- **Conformance report.** The build lists which checks ran per route and marks criteria no tool can check, such as meaningful alt text and reading order, as needing manual review, so a passing build does not read as full conformance. It is a starting point for an accessibility statement.

## Type-safety boundaries

Types carry the most weight where server and client meet, and leak wherever strings or JavaScript enter.

**Where end-to-end types pay off**

1. **Shared `Props` and models.** One `Codable` type defines the server side; the island receives it as flat string-typed attributes (Codable is unavailable under Embedded Swift), so the build plugin generates the conversion and keeps the boundary from drifting.
2. **Typed routes.** A route is a type (`Route.post(slug:)`), so a broken link is a compile error.
3. **Content collections.** The schema is a Swift struct, so malformed frontmatter fails the build with a precise error.
4. **Typed actions.** An island calls `await actions.subscribe(email:)` with shared request and failure types; this is likely the strongest differentiator.
5. **Typed assets and tokens.** Images and design tokens are referenced as generated symbols, not strings.

**Where types leak**

- Attribute and class values remain `String` unless generated typed APIs cover them.
- Anything crossing JavaScriptKit is dynamic unless wrapped by generated bindings.
- Third-party JS widgets sit entirely outside the system.
- Embedded Swift limits `Codable` and generics, so shared types are restricted to flat string-typed attributes on the client (ElementaryUI has no Codable path).

### Sharing code with Swift apps

The shared module ships as its own library product, so an iOS or macOS app can import the site's models, routes and action types and stay in step with the site at compile time.

```swift
// Library product SiteModels: no server, Elementary or Wasm dependencies.
public struct Post: Codable, Sendable {
    public let slug: String
    public let title: String
    public let date: Date
}

public enum Route: Hashable, Sendable {
    case home
    case post(slug: String)
}

public enum SubscribeFailure: Error, Codable, Sendable {
    case invalidEmail, alreadySubscribed
}

// In the iOS app
let link = Route.post(slug: post.slug).url(base: siteURL)  // same URL as the web page and universal link
try await client.call(\.subscribe, email: email)            // throws SubscribeFailure
```

- **Links match.** The app builds universal links from the same `Route` enum, so a renamed route breaks the app build too.
- **Actions get a JSON form.** Each action answers three kinds of request from one handler: form posts (redirect), enhanced requests (HTML fragment), and app calls (JSON). App calls authenticate with bearer tokens, so they need no CSRF token (CSRF for shared web and app actions). The JSON form is new and needs its own decision row.
- **Full Codable on Apple platforms.** The Embedded Swift limits apply only to the Wasm client, so the app uses the shared types as they are.

This is a sketch and has not been compiled.

## Data loading and errors

A page gets its parameters from the route case and its data from one async `load`; a thrown `PageError` picks the response, so pages never parse URLs or build status codes.

```swift
extension PostPage {  // PostPage: PrerenderedPage
    // Prerendered routes: the build asks for every URL to render.
    static func routes(in site: Site<Route>) async throws -> [Route] {
        try await site.posts.all().map { .post(slug: $0.slug) }
    }

    // PrerenderContext has no request; an OnDemandPage's load gets RequestContext instead.
    static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> PostPage {
        guard case .post(let slug) = route,
              let post = try await context.site.posts.find(slug) else {
            throw PageError.notFound
        }
        return PostPage(post: post)
    }
}
```

| Outcome | On-demand route | Prerendered route |
| --- | --- | --- |
| `PageError.notFound` | 404 with the site's not-found page | Build fails, unless the route is listed as allowed to be missing |
| `PageError.redirect(to: Route, permanent: Bool)` | 308 or 307 to the route's URL | A meta-refresh page |
| `PageError.unauthorized` | 401, or a redirect to sign-in if middleware sets one | Build fails: prerendered pages cannot depend on a request |
| Any other error | 500 with the error page; details logged, never shown | Build fails with the error and the route |

`Page` is split into `PrerenderedPage`, whose `load` gets a `PrerenderContext` (site and route only), and `OnDemandPage`, whose `load` gets a `RequestContext` with a non-optional `request`, so reading the request or `isPrefetch` while prerendering does not compile. A type conforming only to the base `Page` compiles but fails the build with a message. The phase 1 package implements this table.

On-demand loaders see `context.isPrefetch`, read from `Sec-Purpose: prefetch` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Sec-Purpose)), so a page fetched ahead of a click can skip side effects and analytics until it is actually shown.

## Databases

Skerry makes a database easy to wire up and does not ship an ORM: it uses existing drivers and adds configuration, lifecycle, migrations and test support around them.

```swift
let site = Site(database: .postgres(Env.databaseURL))     // SQLite by default in development

struct OrdersPage: OnDemandPage {
    let orders: [Order]

    static func load(_ route: Route, in context: RequestContext<Route>) async throws -> OrdersPage {
        OrdersPage(orders: try await context.db.query(
            "SELECT id, total, placed_at FROM orders WHERE customer = \(context.user.id)",
            as: Order.self                                // decoded into the shared Codable model
        ))
    }
}
```

- **Drivers, not an ORM.** PostgresNIO and SQLiteNIO are the defaults; Fluent (through hummingbird-fluent) and others plug in through the integration API. Fluent compiles slowly, so it is not the default.
- **Safe by construction.** Interpolated values in a query become bound parameters, never string concatenation, and rows decode into `Codable` structs that can be the same models a Swift app uses.
- **What the framework owns:** typed configuration from `Env`, a connection pool tied to the server's lifecycle, `context.db` in loaders, actions and middleware, migrations through `swift package skerry db migrate`, and a fresh database per test in `SkerryTesting`.
- **At build time too.** A content-collection loader, `.sql(...)`, reads a database during a static build, so a prerendered site can use one without a server.
- **Its own target.** Drivers live in a `SkerryDatabase` target, so sites without a database do not compile them; the 2026-10-16 benchmark showed what the server stack cost a static site's cold compile.

## Content loaders and incremental builds

Collections load from local files, a headless CMS or a database through typed loaders, and the build tracks which pages read which entries, so a rebuild re-renders only the pages whose inputs changed.

```swift
let posts    = Collection<Post>(loader: .files("content/posts/*.md"))
let products = Collection<Product>(loader: .http(cms.products, refresh: .onWebhook))
let authors  = Collection<Author>(loader: .custom { try await db.authors() })
```

- **One schema, any source.** Every loader decodes into the collection's `Codable` struct, so a bad CMS entry fails the build with the same precise error as bad frontmatter.
- **Dependency graph.** While rendering, the build records which collection entries, assets and components each page read. A changed entry re-renders only its dependents, a changed component the pages that use it, and a changed Swift type falls back to a full render.
- **Content hashes.** Each entry is hashed, so unchanged CMS content is not re-rendered even when the CMS reports an update.
- **Webhooks.** An on-demand route receives CMS webhooks, verifies their signature, and triggers an incremental build for prerendered pages or calls `context.cache.invalidate` for cached on-demand pages (Route caching).
- **A build cache.** Loader results and the graph persist between builds, so CI with a restored cache gets incremental builds too.
- **Benchmarks.** This is what makes large sites fast day to day; the phase 1 benchmark measures a full build, and phase 4 adds a one-entry-changed rebuild.

## Site plumbing

The small files every site needs are generated from the route enum and `Site` config, so they cannot drift from the pages that exist.

| Item | Generated from | Static output | Server output | Phase |
| --- | --- | --- | --- | --- |
| Not-found and error pages | `Site(notFound:, error:)`, ordinary pages | `404.html`, `500.html` | Rendered with the right status code | 1 |
| Redirects | `Site(redirects:)`, keyed by `Route` | Host redirect file where the host supports one, else a meta-refresh page | 308 or 307 response | 1 |
| Sitemap | Every prerendered route except `noindex` pages and routes `robots.txt` disallows; on-demand routes appear when their page lists them in `sitemapRoutes(in:)` | `sitemap.xml` (split past 50,000 URLs) | Same file, served | 1 |
| `robots.txt` | `Site(robots:)`; links the sitemap | `robots.txt` | Same file, served | 1 |
| RSS, Atom and JSON feeds | `GeneratedFile.feed` from `FeedItem`s; a `Collection` supplies them in phase 4 | `feed.xml` | Same file, served | 1 (collections in 4) |
| Other generated files | `Site(generatedFiles:)`: `.text` and `.json` at fixed `.txt`, `.xml` or `.json` paths | The file | Same file, served | 1 |
| Favicons and app icons | One SVG or the app's `.xcassets` AppIcon (Icons) | SVG favicon, ICO, apple-touch-icon, manifest icons | Same files, served | 2 |
| `/.well-known/gpc.json` | Privacy and consent settings | `gpc.json` | Same file, served | 3 |
| `ads.txt` and `app-ads.txt` | Authorized sellers in `Site(ads:)` | `ads.txt`, `app-ads.txt` | Same files, served | With ads |

Feeds take their items from a closure, like `routes(in:)`, so they land with the page core; content collections feed them in phase 4.

### Robots and sitemaps

Sitemaps and `robots.txt` come from the pages and components themselves: an `Image` or `Video` on an indexable page becomes a sitemap entry, and a robots rule that hides a `noindex` page fails the build.

**robots.txt**

- **Rules by route.** `Site(robots:)` takes `Route` cases, not path strings, so renaming a route updates its rule.
- **AI crawlers by purpose.** The framework keeps the user-agent tokens in three lists, because blocking the wrong kind has different costs:

  | Purpose | Tokens | Blocking it |
  | --- | --- | --- |
  | Training | `GPTBot`, `ClaudeBot`, `Google-Extended`, `Applebot-Extended`, `CCBot`, `meta-externalagent` | Keeps content out of model training; `Google-Extended` and `Applebot-Extended` are control tokens that do not affect search |
  | AI search | `OAI-SearchBot`, `Claude-SearchBot`, `PerplexityBot`, `meta-webindexer` | Removes the site from those assistants' search results |
  | User-initiated fetchers | `ChatGPT-User`, `Claude-User`, `Perplexity-User`, `meta-externalfetcher` | May not work: vendors say these act for a user and may ignore robots.txt |

  `.blockAICrawlers()` blocks the training list by default; `.blockAICrawlers(.training, .search)` adds AI search. Tokens come from each vendor's documentation.
- **Safe staging.** Outside production (from `Env`), every response gets an `X-Robots-Tag: noindex` header and robots.txt allows crawling, with no setup. Disallowing crawling would hide the `noindex` from Google, which can then still index linked staging URLs, the same reason the conflict check below exists. Putting staging behind authentication is recommended as well.
- **Conflict check.** A page marked `noindex` that robots also disallows is a build error: crawlers cannot fetch it, so they never see the `noindex`.
- **Sitemap link.** The `Sitemap:` line is added with an absolute URL.

**Sitemap entries**

| Entry | Comes from | Emits | Phase |
| --- | --- | --- | --- |
| Page URL | Every indexable prerendered route; on-demand routes opt in with `sitemapRoutes(in:)` | `loc`, plus `lastmod` from the content's date or file change; `priority` and `changefreq` are left out because Google ignores them | 1 |
| Language versions | Locales on the route enum | `xhtml:link` alternates per locale | 1 |
| Images | Every `Image` on an indexable page | `image:image` with `image:loc`, up to 1,000 per page | 2 |
| Videos | `Video(src:, title:, description:, thumbnail:, duration:)`, all but duration required | `video:video` with thumbnail, title, description, content or player URL, duration, publication date; the same data adds a `VideoObject` to the page's JSON-LD | 2 |
| News | A `Collection` marked as news | `news:news` for articles from the last two days | 4 |

Past 50,000 URLs or 50 MB uncompressed, output splits into a sitemap index. The Google rules here (ignored tags, image tag deprecations, limits) were confirmed against Google Search Central on 2026-10-16. Video descriptions are capped at 2,048 characters and durations at 1 to 28,800 seconds, and a news sitemap holds at most 1,000 `news:news` entries.

### Route history

Renamed and removed routes keep their old URLs working: the route enum carries a typed history, and the build generates the redirects.

```swift
extension Route {
    static let history: [RouteChange] = [
        .renamed(from: "/blog/:slug") { .post(slug: $0["slug"]) },
        .removed("/promo", redirectTo: .home),
    ]
}
```

- **Redirects everywhere.** Each entry becomes a 308 on the server and an entry in the host's redirect file, or a meta-refresh page on plain static hosts (Site plumbing, Deployment targets).
- **No collisions or chains.** The build fails if an old pattern collides with a current route, and flattens redirect chains to one hop.
- **No silently dropped URLs.** The build compares against the previous deploy's sitemap and warns when a URL disappears without a history entry.
- **Limits in phase 1.** Collision checks for patterns with captures catch a pattern whose placeholder form parses as a current route, or one a built route matches; a pattern that only overlaps an on-demand route with different literals is not caught. A pattern's target is checked once a concrete old URL is known from the previous sitemap, and the comparison needs the previous deploy's output on disk (`build --previous <dir>`). Permanent redirects use 308 and temporary ones 307 everywhere, route history included, since 301 can turn a POST into a GET.

A static table is used instead of attributes on enum cases, since those would need macros (Decisions).

### Typed fragments and link checking

Links to a section of a page are typed too: headings carry anchor symbols, so a broken `#section` link fails the build instead of the reader's scroll.

```swift
struct PostPage: PrerenderedPage {
    enum Anchors: String, PageAnchor { case discuss }
    // … Heading("Discuss this post", id: Anchors.discuss)
}

Link(to: .post(slug: "typed-routes"), fragment: PostPage.Anchors.discuss) { "Join the discussion" }
```

- **Per-page anchors.** Each page type declares `enum Anchors: String, PageAnchor` (a case can return `aliases`), headings take them through `Heading(…, id:)`, and links name them. The build checks that a link's route resolves to the page type whose `Anchors` it named and that the rendered page has the id, and rejects duplicate ids; this runs at build rather than compile time, because `Link(to:)` resolves the page type from a runtime route. A declared case the page never renders is caught when a link uses it, but an unused case is not. Site-wide `Fragment` symbols stay for anchors shared across pages, and headings without an id get none.
- **Markdown links** between entries, such as `[see](/posts/hello#installation)`, are resolved at build and fail when the page or anchor does not exist.
- **Renamed headings** keep their old ids as aliases, rendered as an empty `<span id>` inside the heading, so existing deep links keep working.
- **External links**, optionally: checked with cached, rate-limited HEAD requests, as warnings, since outside sites change without notice.

Swift pages get this in phase 1, Markdown collections in phase 4.

## Caching

Every output gets cache headers by type, and only content-hashed files are cached forever.

| Output | Cache-Control | Validation |
| --- | --- | --- |
| Hashed assets (CSS, images, fonts, Wasm module, loader) | `public, max-age=31536000, immutable` | None needed; the file name changes with the content |
| Prerendered HTML | `public, max-age=0, must-revalidate` | `ETag` from the build's content hash |
| On-demand HTML | `private, no-cache` by default; a page can opt into `public, s-maxage=N` | `ETag` from the rendered bytes |
| SSE streams | `no-store` | None |
| Action responses | `no-store` | None |

`Vary: Cookie` is added only where the optional `js=1` hint cookie is enabled, since it fragments CDN caches (Progressive enhancement).

**Query parameters that do not change the page.** Route enums list every query parameter a page reads, so the framework sends `No-Vary-Search: key-order, params, except=(...)` naming only those ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/No-Vary-Search)). URLs that differ only by parameter order or by tracking parameters such as `utm_source` then share one browser cache entry, and a page prefetched through speculation rules is reused when the clicked link carries extra parameters. The speculation rules the framework emits carry the matching `expects_no_vary_search` hint.

**Compression dictionaries (experimental).** Hashed assets get a new name each release, so the previous version is still in the browser's cache when the next one ships. With Compression Dictionary Transport ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Compression_dictionary_transport), RFC 9842), each Wasm module and stylesheet is sent with a header such as `Use-As-Dictionary: match="/assets/islands.*.wasm"`, and the next version is served as a delta against it (`Content-Encoding: dcb` or `dcz`, with `Vary: accept-encoding, available-dictionary`). MDN names Wasm binaries as a good fit for this delta compression. The build precomputes deltas against the previous release, which needs a server or CDN that can serve them, so it starts on the container target and lands with islands in phase 5.

**Conditional requests.** Every page carries an `ETag` and, where its content has a date, `Last-Modified`; the server and host adapters answer `If-None-Match` and `If-Modified-Since` with `304 Not Modified`, so repeat visits and crawler recrawls cost almost nothing (People and programs).

### Route caching

On-demand pages can be cached by the server or a CDN, with typed tags for invalidation, after Astro 7's route caching (`cache.set` and `cache.invalidate`).

```swift
struct ProductPage: OnDemandPage {
    let product: Product

    static func load(_ route: Route, in context: RequestContext<Route>) async throws -> ProductPage {
        let product = try await context.db.product(route.id)
        context.cache.set(maxAge: .minutes(5), staleWhileRevalidate: .hours(1),
                          tags: [.product(product.id), .catalog])
        return ProductPage(product: product)
    }
}

// In an action, after the price changes:
try await context.cache.invalidate(.product(id))
```

- **Typed tags and route rules.** Tags are cases of a site enum, so a misspelled tag cannot silently purge nothing, and defaults for groups of routes use route cases instead of path globs: `Site(cache: [.post: .public(maxAge: .hours(1))])`.
- **Providers.** An in-memory cache in the Hummingbird server by default; CDN providers through the deployment adapters, which map tags to the host's purge API; Redis or another shared cache through the integration API when more than one server runs.
- **It uses what exists.** CMS webhooks (Content loaders) call `invalidate`, the cache key follows `No-Vary-Search`, and cached responses keep their ETags.
- **No user's page reaches another user.** A page that reads the session or cookies cannot go into a shared cache unless it is marked per-user (`.private` or `vary: .user`); otherwise the build or the server refuses.
- **Visible in development.** Astro skips caching in dev; Skerry runs it in a would-cache mode that logs each decision.

### Prefetching and prerendering

Every route is known at build, so the framework generates the browser's prefetch and prerender hints from the route table instead of leaving them to hand-written URL patterns.

```swift
let site = Site(speculation: .init(
    default: .prefetch(.moderate),                        // on hover or pointer-down
    rules: [
        .prerender(.moderate, routes: [.post, .about]),   // static pages are safe to prerender
        .never(routes: [.signOut, .checkout]),            // side effects or personal state
    ]
))
```

- **Speculation rules from typed routes.** Route cases become the URL patterns the rules use, so a renamed route updates them and a typo does not compile. Prerendered pages may be prerendered; on-demand pages get prefetch only by default; actions, `/_*` framework endpoints and sign-out are never speculated. The rules carry `expects_no_vary_search` (Caching).
- **No inline script.** The rules ship as a JSON file named by the `Speculation-Rules` response header, so the CSP is unchanged. On hosts that cannot send headers they go inline, allowed by CSP's `'inline-speculation-rules'` keyword or a hash, and the build picks per host. Chromium browsers act on the rules and others ignore them, so pages work either way (Browser support floor).
- **Prerendered pages wait to be seen.** A prerendered page runs before anyone sees it, so the framework's scripts check `document.prerendering` and wait for `prerenderingchange`: analytics counts the view only when shown, live updates and WebSockets connect only then, the proof-of-work challenge and the consent banner's logic run only then, and islands mount but defer fetches with side effects. Sites get the same helper for their own scripts.
- **Server side.** Requests with `Sec-Purpose: prefetch` (or `prefetch;prerender`) do not count toward rate limits or analytics, and on-demand loaders can skip expensive work through `context.isPrefetch`. Sign-out can send `Clear-Site-Data` with its prefetch and prerender cache values, so a page prefetched while signed in is not shown after signing out; which browsers support those values is to be checked.
- **Other hints, generated.** The hero image's `fetchpriority="high"` and preload, font preloads, `<link rel="preconnect">` for `.direct` third parties from the registry, and preloads for the island loader and its Wasm bundle with `crossorigin`. The same preloads can go out as 103 Early Hints for on-demand routes on the server and on hosts that turn `Link` headers into Early Hints, such as Cloudflare; whether Hummingbird can send a 103 response is to be checked.
- **The back/forward cache.** Pages stay eligible for instant back and forward navigation: no `unload` handlers, no `no-store` on HTML (only on action responses), and live-update and WebSocket connections close on `pagehide` and reopen on `pageshow`. The build report flags routes that would be excluded and why.
- **Visible.** `skerry explain` shows each route's speculation rule, preloads and back/forward-cache eligibility, and the deploy check confirms the `Speculation-Rules` header arrived.

## Security headers

The framework knows every script, style, island, image origin, embed and form on a page, so it generates strict headers per route instead of asking authors to write them; authors only declare exceptions, and a resource the policy would block is a build error, not a console error in production.

```swift
let site = Site(
    security: .strict
        .allowImages(from: "https://cdn.example.com")
        .cors(for: .action(\.subscribe), .origins(["https://app.example.com"], credentials: true))
        .hsts(.preload)  // opt-in: preload is hard to undo
)

struct PlaygroundPage: PrerenderedPage {
    static let security = PageSecurity.crossOriginIsolated  // COOP + COEP, for threaded Wasm
    // meta, content and load as in the Phase 1 example
}
```

| Header | Default | Changes when |
| --- | --- | --- |
| `Content-Security-Policy` | `default-src 'self'`; scripts by hash; `object-src 'none'`; `base-uri 'none'`; `form-action 'self'`; `frame-ancestors 'none'`; `upgrade-insecure-requests` | A page has an island, or a proof-of-work form using a memory-hard function (adds `'wasm-unsafe-eval'`), a remote image or embed (adds that origin), or a declared third-party script (adds it, with Subresource Integrity required) |
| `Strict-Transport-Security` | `max-age=63072000; includeSubDomains`, production only | `.hsts(.preload)` adds `preload` |
| `X-Content-Type-Options` | `nosniff` | Never |
| `Referrer-Policy` | `strict-origin-when-cross-origin` | Per page, if needed |
| `Permissions-Policy` | Camera, microphone, geolocation and similar features off | An island declares the feature it uses, for example `.permissions([.camera])` |
| `X-Frame-Options` | `DENY`, for older browsers beside `frame-ancestors` | A page allows framing |
| `Cross-Origin-Opener-Policy` | `same-origin` | `.allowPopups` for OAuth or payment popups |
| `Cross-Origin-Resource-Policy` | `same-origin` on assets | Assets marked public get `cross-origin` |
| `Cross-Origin-Embedder-Policy` | Not sent | `PageSecurity.crossOriginIsolated` |
| CORS headers | Not sent: same-origin only | A route or action opts in |
| `Accept-CH` | Not sent | An on-demand route reads a client hint |
| `Integrity-Policy` | `blocked-destinations=(script), endpoints=(default)` | Report-only during rollout |
| `Reporting-Endpoints` | `default` pointing at the framework's report endpoint | A site sends reports to its own collector instead |

**CSP.** Hashes, not nonces: prerendered pages are identical for every visitor, so a per-response nonce is impossible, and hashes keep pages cacheable. The live-update enhancer swaps HTML fragments, so opt-in Trusted Types (`require-trusted-types-for 'script'`) ships with one framework-owned policy for it, needed only in browsers without setHTML() (Live updates).

**Hash algorithms.** CSP hashes and `integrity` attributes accept SHA-256, SHA-384 and SHA-512, and a site picks them: `Site(security: .init(hashes: .init(csp: .sha256, integrity: .sha384)))`, the defaults, or `.all(.sha512)`. SHA-256 has no practical attack for this use, so the setting exists for compliance rules that require SHA-384 or stronger. The cost is size: a hash is 44, 64 or 88 characters, and the CSP header carries one per script and style, while some proxies and CDNs reject headers above about 8 KB. So CSP defaults to SHA-256 and `integrity` to SHA-384, where the cost is per tag in the HTML.
- SHA-384 and SHA-512 are added in pure Swift next to the existing SHA-256 (SHA-384 is SHA-512 with different initial values, truncated), so the core still avoids swift-crypto.
- A route uses one algorithm; browsers accept any matching hash, so mixing adds nothing.
- An integration's declared hash, in any algorithm, verifies its file; the CSP uses the site's algorithm.
- The build warns when a route's CSP header passes a size limit and names the scripts and styles behind it.
- ETags stay SHA-256; they are cache keys, not security.

**Integrity by default.** `Integrity-Policy` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Integrity-Policy)) makes the browser block any script or stylesheet loaded without integrity metadata, and block `no-cors` requests for those types. The framework writes every `<script>` and stylesheet `<link>`, so it adds `integrity` hashes and `crossorigin` to all of them and sends `Integrity-Policy: blocked-destinations=(script), endpoints=(default)`. A third-party script then needs an integrity hash and a host that answers with CORS, or it will not load. Chrome 138, Firefox 145 and Safari 26 enforce it for scripts; no browser enforces it for stylesheets by default (Firefox has it behind a preference), so stylesheets still get integrity hashes but `style` joins the policy only once the floor's browsers enforce it.

**Report-only rollout.** `.reportOnly` applies to every policy, not just CSP: the framework sends the report-only form of each header, `Content-Security-Policy-Report-Only`, `Cross-Origin-Embedder-Policy-Report-Only` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Cross-Origin-Embedder-Policy-Report-Only)), `Integrity-Policy-Report-Only` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Integrity-Policy-Report-Only)) and `Permissions-Policy-Report-Only` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Permissions-Policy-Report-Only), experimental). `Reporting-Endpoints` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Reporting-Endpoints)) declares the framework's `default` endpoint, and each policy names it itself: CSP through `report-to default`, `Integrity-Policy` through `endpoints=(default)`, and COEP through a `report-to="default"` parameter. Permissions-Policy has no field for it, so its reports fall back to `default`, in Chromium only, where Permissions-Policy is supported. CSP also sends `report-uri` for browsers without `report-to`, which Firefox gained only in 149, and Firefox's `Integrity-Policy-Report-Only` logs to the console and ignores `endpoints`.

**CORS.** Bad combinations cannot be written: `.any` takes no credentials, and `.origins([...], credentials:)` lists exact URLs. Preflight `OPTIONS` requests and `Vary: Origin` are handled automatically. The iOS app's JSON calls need no CORS, since only browsers on another origin enforce it.

**Cross-origin isolation.** `PageSecurity.crossOriginIsolated` sets COOP `same-origin` and COEP `require-corp` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Cross-Origin-Embedder-Policy)), which unlock `SharedArrayBuffer` for threaded Wasm islands in every current browser. `.credentialless` is an opt-in: it loads cross-origin images without cookies instead of requiring every image host to send CORP, but Safari does not support it, so there the page is not isolated. The loader checks `crossOriginIsolated` and falls back to single-threaded islands when it is false. The build then checks that every cross-origin script and frame on that page can load under COEP, and names the ones that cannot.

**Client hints.** Hints such as `Sec-CH-Prefers-Reduced-Motion` and `Save-Data` are typed as optionals, so code must handle a browser that sends none; most browsers outside Chromium send few or none. Each hint read adds a `Vary` entry, so hints are allowed only on on-demand routes, never prerendered ones, and they may trim bytes but never remove features, as in Progressive enhancement.

**Fetch metadata.** Actions reject cross-site requests that are not navigations, using `Sec-Fetch-Site` and `Sec-Fetch-Mode` ([MDN guide](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Fetch_metadata)); this backs up the CSRF token rather than replacing it.

**Static hosts.** Headers ship in the host's header file where one exists (for example `_headers`). Otherwise CSP falls back to a `<meta>` tag, which cannot carry `frame-ancestors` or reporting, and the build lists the headers it could not apply. In phase 1, which ships no scripts, the CSP is `script-src 'none'`, and `Integrity-Policy` with `endpoints=(default)` and `Reporting-Endpoints` are sent only by the server, which serves the report endpoint at `/_skerry/reports`; static hosts get neither.

**Checks.** `SkerryTesting` can assert a route's headers, and the build prints a per-route header report. The header values were checked against MDN and the OWASP HTTP Headers Cheat Sheet on 2026-10-16: the defaults match OWASP's recommendations, with `Cross-Origin-Resource-Policy: same-origin` stricter than OWASP's `same-site` example (use `same-site` when assets are shared across subdomains), and `Permissions-Policy` honored by Chromium only.

## Third-party resources

Every third-party resource is downloaded at build, proxied through the site's origin, shown as a facade, or loaded directly, set per resource, with download as the default: the CSP stays close to `'self'`, `Integrity-Policy` covers every script, visitors' browsers do not contact third parties, and files are pinned by hash.

```swift
Site(thirdParty: [
    .font(.googleFonts("Inter", weights: [400, 700])),          // .download
    .script("https://cdn.jsdelivr.net/npm/chart.js@4.4.1"),    // .download
    .analytics(.plausible, mode: .proxy(path: "/_p")),
    .embed(.youtube, mode: .facade),
    .script(.stripe, mode: .direct),  // the preset forbids download
])
```

| Mode | Use for | What the framework does |
| --- | --- | --- |
| `.download` (default) | Fonts, static images, version-pinned JS and CSS | Fetches at build into hashed assets; records URL, hash, license and fetch date in a lockfile; adds `integrity`; lowers JS to the browser floor |
| `.proxy` | Things that change or are per request: analytics endpoints, remote images not known at build, third-party APIs | A same-origin route forwards to an allowlisted upstream; on static hosts the deployment adapter writes a host rewrite instead |
| `.facade` | Embeds such as YouTube, Vimeo and maps | A thumbnail downloaded at build; without JS a link to the content, with JS the iframe loads on click |
| `.direct` | Things that must load from the vendor, such as Stripe.js and CAPTCHAs | Adds the origin to the CSP, requires `integrity` where the version is pinned, checks COEP, lists the origin in the privacy report |

- **Presets know vendor terms.** Stripe.js must load from Stripe to stay PCI-compliant, and similar terms apply to Google Maps and CAPTCHA services, so their presets refuse `.download` and `.proxy` and record why.
- **The proxy is not an open proxy.** It reaches exact allowlisted hosts and paths only, never follows redirects elsewhere, strips cookies and client headers in both directions, and enforces size, content-type and rate limits; anything looser is a server-side request forgery hole.
- **Downloads go stale.** `swift package skerry vendor update` refreshes them and shows the diff; the build warns past a set age or on a known advisory.
- **Loaders that load more code**, such as gtag-style scripts, cannot be downloaded whole; the build detects scripts that fetch code from elsewhere and requires `.direct` or `.proxy`.
- **Privacy report.** The build lists every third-party origin a visitor's browser can contact and its mode, which feeds Privacy and consent.
- **Ad blockers.** First-party proxying also gets past blockers; that is fine for consented, privacy-respecting analytics, and the proxy honors `Sec-GPC` and consent by default so it does not override visitors' choices.

## Privacy and consent

The framework knows every cookie and every third party, so the build decides whether a consent banner is needed at all, ships a no-JS banner only when it is, and honors Global Privacy Control by default.

```swift
let session = Cookie<SessionID>("sid", purpose: .essential)
let theme   = Cookie<Theme>("theme", purpose: .preferences)

Site(thirdParty: [
    .analytics(.plausible, mode: .proxy(path: "/_p"), purpose: .analytics),
    .embed(.youtube, mode: .facade, purpose: .marketing),
])
```

**Step one: is consent needed?** If every cookie is essential (sessions, CSRF, the flash cookie) or the site is cookieless, the build reports that no banner is required and ships none, since EU rules require consent only for non-essential storage and tracking. Otherwise it lists exactly which cookies and third parties trigger the requirement.

**Step two: the built-in banner.**

| Requirement | How it is met |
| --- | --- |
| Rejecting is as easy as accepting | "Accept all" and "Reject all" of equal weight; per-category choices; nothing pre-ticked |
| Works without JS | A form that posts to a consent action, redirects back and sets the consent cookie, which is itself essential |
| Prerendered pages stay cacheable | The banner is always in the HTML, with no `Vary: Cookie`. With JS, the loader hides it once a choice is stored. Without JS it stays visible until a choice is made, because server-side analytics (the `<noscript>` pixel, conversions recorded in handlers) and cookies set by the server run without JS; on-demand routes decide on the server from the consent cookie. Only categories that are purely client-side trackers are hidden under `@media (scripting: none)` |
| Nothing runs before consent | Non-essential `.direct` scripts are emitted inactive and started after consent; the proxy drops requests without consent; a facade click counts as consent, with a one-line notice |
| The server cannot cheat | Setting a non-essential `Cookie<T>` without consent is a no-op plus a log entry; a test helper asserts it |
| Choices can change | A built-in `/privacy/choices` route and a `PrivacyChoicesLink()` for footers |
| Proof of consent | The consent cookie stores categories, a timestamp and the policy version; a new policy version prompts again |
| Cookie table | `CookieTable()` renders every cookie with purpose and lifetime from the registry |

Advertising consent frameworks such as the IAB's TCF are out of scope; an `.external(cmp)` escape hatch lets those sites bring their own consent tool, and the build then marks consent as managed outside the framework.

**Privacy signals.**

| Signal | Status | Treatment |
| --- | --- | --- |
| Global Privacy Control: `Sec-GPC: 1` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Sec-GPC)) and `navigator.globalPrivacyControl` | Active; binding as an opt-out of sale or sharing in California and several other US states | Honored by default as rejecting non-essential categories |
| Do Not Track: `DNT` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/DNT)) | Deprecated and non-standard; the specification was discontinued | Read as a legacy signal; `.dnt(.treatAsGPC)` is off by default |

- **On-demand routes** read a typed `context.privacy.gpc` in loaders, actions and middleware.
- **Prerendered pages** check `navigator.globalPrivacyControl` in the loader, so caching is unaffected.
- **The proxy** sees `Sec-GPC` on every forwarded request and drops sale or sharing traffic server-side, even for fully static pages.
- **The banner** opens with non-essential categories refused when GPC is on and says the signal was honored; visitors can still opt in explicitly.
- **Declaring support.** The build writes `/.well-known/gpc.json`, served as `application/json`, with `{"gpc": true, "lastUpdate": "<date>"}` as the GPC specification defines; `Sec-GPC` is exactly `1`.
- **US opt-out link.** A `DoNotSellLink()` for California-style laws, wired to the same consent state.

Showing the banner everywhere is the default; showing it only in the EU and UK needs a country header from the host, so it works only on on-demand or edge routes. The framework provides mechanisms, not legal advice, and the docs should say so. Together with the third-party report, the build's privacy report (cookies, third parties, signals honored, whether consent is required) is raw material for a privacy policy.

## Legal documents

The privacy policy, terms, imprint and accessibility statement are ordinary content written by the owner or their lawyer; the framework never writes legal text. It fills in the factual parts from what the site actually does, keeps every version, and links the documents from everywhere.

```markdown
---
document: privacy
version: 2026-10-01
effective: 2026-10-15
summary: "Added server-side analytics; no new data shared."
material: true
---
# Privacy policy

...written by the owner...

## What this site collects

:::privacy-inventory
```

- **A `Legal` collection with typed frontmatter:** document type, version, effective date, summary, whether the change is material, and language. Bad frontmatter fails the build.
- **Generated facts.** `privacy-inventory` expands into what the privacy and consent registries hold: cookies with purpose and lifetime, third parties and processors, analytics and ads, whether GPC is honored, and spam checks that send data elsewhere. When a registry changes, the build warns that the policy may need a new version. The accessibility statement is generated the same way from the accessibility results.
- **Every version kept.** `/privacy/` is current, older versions stay at `/privacy/2026-10-01/`, a changes page shows the differences with the summary, and an Atom feed announces new versions; route history keeps old links working.
- **Easy to find.** Footer links are automatic, every page carries `<link rel="privacy-policy">` and `<link rel="terms-of-service">` (RFC 6903), and section headings get typed anchors.
- **Never blocked.** No consent banner, proof of work, sign-in or script stands in front of them. They are zero-JS pages with a print stylesheet, also served as plain text or Markdown for programs (People and programs).
- **Acceptance, for sites with accounts.** Sign-up forms get a required checkbox that is never pre-ticked and links to the current version. The owner stores the accepted version and time. After a material change, `context.legal.needsAcceptance(.terms)` shows a plain form page before the next protected action, which works without JS; minor changes show a notice.
- **One text for the site and the app.** The shared module exposes the documents, so the app shows the same text offline, and the App Store Connect URLs come from the same routes (App promotion).
- **Translations.** Each translation is tied to a document version, the frontmatter can name the legally binding language, and a translation behind its source is a build warning.

## Analytics and ads

Analytics is server-side by default, with client-side tags such as gtag as an opt-in; ads are also server-side by default, through one `AdSlot` API where ad scripts in the page are an explicit, contained opt-in.

### Analytics

| Mode | Runs in the browser | Suits |
| --- | --- | --- |
| `.server` (default) | A roughly 1 KB first-party beacon (`navigator.sendBeacon`), with an `<img>` pixel inside `<noscript>` as the no-JS fallback | Page views and engagement through the site's own endpoint; conversions from action handlers; forwarded to GA4 with the Measurement Protocol, which gives partial GA4 reports (GA4 caveats) |
| `.client(.proxied)` | gtag.js served and collected through the site's origin | Full GA4 behavior such as enhanced measurement or Ads remarketing; targets Google's supported first-party serving (server-side Tag Manager and its tag gateway) |
| `.client(.direct)` | gtag.js from Google | Simplest setup; adds Google's origins to the CSP and privacy report; loads only after consent |

gtag.js cannot use `.download`: it is built per measurement ID, changes over time and loads further code.

```swift
enum AnalyticsEvent: Sendable {
    case pageView
    case signUp(method: SignUpMethod)
    case purchase(value: Decimal, currency: Currency, items: [LineItem])
}
```

1. **Typed, shared events.** Events live in the shared module, so server, islands and the iOS app send the same ones; the GA4 adapter maps them to Google's recommended names (`sign_up`, `purchase`). Parameter types have no slot for raw emails or phone numbers, which GA4's terms forbid.
2. **Page views from the beacon.** Prerendered pages never reach Swift, so the loader sends page, referrer and engagement time (from tab visibility) to `/_a`; prefetches (`Sec-Purpose`) do not count, and a prerendered page counts only when shown.
3. **Conversions from the server.** `actions.subscribe` emits `.signUp` from the handler, so conversions count with JS off, with blockers, and when the tab closes right after submitting.
4. **The endpoint prepares the data.** It checks consent and `Sec-GPC`, filters known bots, derives coarse location from the host's country header, drops or truncates the IP address, and forwards through the Measurement Protocol; the API secret stays server-side in `Env`.
5. **Fan-out.** The same events can go to Plausible, PostHog, Matomo or the site's own database through adapters.

**Identity and consent.** With analytics consent, a first-party `Cookie<ClientID>(purpose: .analytics)` keeps GA4 users and sessions intact. Without it there is no cookie: the event is dropped, or counted cookieless with a daily-rotating salted hash, as Plausible does; whether that needs consent depends on jurisdiction, so the docs say to check with counsel. For client modes, the framework's consent state drives Google Consent Mode v2 (denied by default, updated on choice); for `.server`, the Measurement Protocol payload has only two consent fields, `ad_user_data` and `ad_personalization`, with no analytics field, so analytics consent is enforced by not sending or by the cookieless path, and GPC or a refusal of ads sets both fields to `DENIED`.

**GA4 caveats.** These follow Google's current Measurement Protocol docs.

- **Server-only GA4 is partial.** Google says the Measurement Protocol is meant to augment its tag, which must also be used, and that sending only through it may give partial reporting. The `.server` default stays, because the same pipeline feeds Plausible, PostHog and a site's own database, but the GA4 adapter warns that reports will be partial and points to `.client(.proxied)` for full GA4.
- **Fields.** Required: `api_secret` and `measurement_id` (query parameters) and `client_id`. Recommended: `session_id` and `engagement_time_msec`, without which events may not count toward engaged sessions or realtime; `session_id` must arrive within 24 hours of the session start. The Measurement Protocol does not derive traffic sources by itself.
- **Location and device.** GA4 never uses the request's IP or user agent implicitly; without tagging it has no location or device data unless the endpoint sends `user_location.country_id` (from the host's country header) or a truncated `ip_override`, and `user_agent` or a `device` object.
- **Limits.** 25 events per request, 25 parameters per event, a 130 kB body, and events backdated up to 72 hours.

**Two ways to reach GA4.** The adapter offers both and takes the same typed events, so switching changes one line of configuration, not the site's code. Google says the Measurement Protocol "will remain operational" with no plans for deprecation, while recommending the Data Manager API for new server-to-server integrations ([Google](https://developers.google.com/analytics/devguides/collection/protocol/ga4)).

| | `.ga4(.simple(secret:))`, the default | `.ga4(.advanced(.dataManager))` |
| --- | --- | --- |
| API | Measurement Protocol | Data Manager API, `POST https://datamanager.googleapis.com/v1/events:ingest`; version 1.6 (May 2026) accepts any non-reserved event for web and app streams ([Google](https://ads-developers.googleblog.com/2026/05/data-manager-api-introducing-support.html)) |
| Setup | One API secret in `Env` | A Google Cloud project with the API enabled, OAuth through Application Default Credentials (no API keys), and the identity given Editor or Administrator on the GA4 property ([setup guide](https://developers.google.com/data-manager/api/get-started/set-up-access)) |
| Errors | Only from the validation endpoint; bad production events are dropped silently | On every request, fast-fail: one bad event fails the whole batch, so the adapter validates events before sending |
| Destinations | One GA4 stream per request | Up to 10 per request, such as GA4 plus Google Ads conversions |
| Typed commerce fields | Generic parameters | `transactionId`, `conversionValue` and `cartData` |
| Encryption | None | Optional, for hashed user identifiers only, with the site's own key in Google Cloud KMS or AWS KMS ([Google](https://developers.google.com/data-manager/api/devguides/concepts/encryption)) |
| Limits | 25 events per request, 130 kB body | 2,000 events per request; 300 requests a minute and 100,000 a day per Cloud project |

- **Near parity for GA4 events** ([field mappings](https://developers.google.com/data-manager/api/devguides/events/analytics/measurement-protocol/upgrade/field-mappings)). User and client IDs, user properties, session and engagement parameters, timestamps up to 72 hours back, user data, location and device all map. Only the Measurement Protocol has `validation_behavior` and per-user-property timestamps; the Data Manager API's validation is `validateOnly: true`.
- **"Advanced" means for advertisers and Google Cloud deployments, not better for everyone.** Its extras are several destinations, typed commerce fields and encrypted identifiers, all of which matter mainly when sending conversions to Google Ads. `swift package skerry analytics setup ga4` recommends advanced for sites that use Google Ads or run on Google Cloud, and simple otherwise.
- **Tokens without a client library.** There is no Swift client, so the adapter calls REST with the `https://www.googleapis.com/auth/datamanager` scope and gets OAuth tokens itself: from the metadata server for a service account attached on Cloud Run, GKE or Compute Engine, and from `gcloud` application-default credentials (user or impersonated service account) in development. Google's setup guide does not mention Workload Identity Federation for other hosts, so how a server elsewhere authenticates without a key file is to be confirmed; a service account key, which Google discourages but allows, needs a named override.
- **Consent is per request or per event, not per destination.** The Data Manager API takes the same two fields as the Measurement Protocol, `adUserData` and `adPersonalization`, labeled as Digital Markets Act consent, so the two-field caveat above applies to both modes. When consent differs between destinations, for example analytics granted and advertising refused, the adapter sends separate requests, so a destination without consent never receives the event.
- **The setup command checks itself.** It prints the `gcloud` commands with the project and service account filled in, then requests a token and sends a `validateOnly` event. The deploy check flags a static deployment that enables a server analytics adapter.

The dev server sends to the Measurement Protocol's validation endpoint and logs events locally, and `SkerryTesting` can assert that an action emitted an event.

### Campaign links

Campaign tags are typed where links are built and parsed where visits arrive.

```swift
// Shared module: the site, the iOS app's share sheet and email templates use the same values
enum Campaign: CampaignParameters {
    case newsletter(issue: Int)
    case launch2026(channel: Channel)
    case podcast(episode: Int)

    var source: String { … }
    var medium: CampaignMedium { … }       // .email, .social, .cpc, .qr
    var name: String { … }
}

Link(to: .post(slug: "hello"), campaign: .newsletter(issue: 42))
// /posts/hello/?utm_source=newsletter&utm_medium=email&utm_campaign=issue-42
```

- **Consistent by construction.** The medium is an enum and names are generated in lowercase, so "Email" and "email" cannot split one campaign in the reports. `CampaignParameters` has no slot for an email address or user ID, since personal data in tags leaks into analytics and logs and GA4's terms forbid it.
- **One campaign everywhere.** App Store links get the matching provider and campaign tokens (`pt`, `ct`), QR codes carry the campaign, and the app's share links use the same type.
- **Short links.** `/go/spring` redirects to the page with the campaign added; they are defined through the redirect system, so a renamed route cannot break a printed link or a podcast mention.
- **A link builder.** `/_dev/links` and `swift package skerry links` build campaign URLs from the typed campaigns for people who do not write Swift.
- **No tags on internal links.** The link checker warns on internal links with UTM tags, which restart sessions and break attribution.
- **Arrival.** `No-Vary-Search` already ignores tracking parameters and canonical URLs never carry them (Caching). The beacon reads the campaign on arrival and attaches it to the page view; with analytics consent it stays with the first-party session, so a later conversion from an action handler is credited to it. The Measurement Protocol does not derive traffic sources, so the GA4 adapter sends them explicitly; the exact field is to be checked. On-demand routes and actions read a typed `context.campaign`. With JS, the beacon then removes the tags from the address bar (`history.replaceState`), so shared copies of the page do not inflate the campaign.
- **Click IDs are advertising data.** `gclid`, `fbclid`, `msclkid` and similar are per-person ad identifiers, not campaign labels: without advertising consent they are dropped and never stored or forwarded, and with it the GA4 and Ads adapters pass them on.

**Email campaigns.** `Email` is built from the same components, so its links take the campaign automatically, and the type separates marketing from transactional mail.

```swift
let issue = Email(.marketing(campaign: .newsletter(issue: 42))) {
    Heading("What's new in October")
    Link(to: .post(slug: "hello"), id: .headline) { "Read the post" }   // utm_content=headline
    AppStoreBadge(.main)                                                // ct=newsletter-42
}

let reset = Email(.transactional) {
    Link(to: .resetPassword(token: token)) { "Reset your password" }    // never tagged
}
```

- **Marketing mail** sets the campaign once; every link gets the tags, with `utm_content` from its typed `id`, as an absolute URL, in both the HTML and plain-text parts. It cannot be built without `List-Unsubscribe` and `List-Unsubscribe-Post` (one-click unsubscribe, RFC 8058), which Gmail and Yahoo require of bulk senders, and the unsubscribe link itself is never tagged.
- **Transactional mail** (password resets, sign-in links, receipts, security alerts) takes no campaign; adding one does not compile, since links carrying tokens should stay plain.
- **Provider tracking off by default.** Email providers' click tracking rewrites every link through their servers, and open tracking is unreliable since Apple Mail Privacy Protection preloads images, so both are opt-in and listed in the privacy report.
- **Checked.** A dev page previews every email with its links, `SkerryTesting` asserts tags on marketing mail and none on transactional mail, and the link checker covers email links.

### Experiments

A/B tests are typed, rendered at build and assigned at the edge or on the server, so they need no client-side script, cause no flicker and keep pages cacheable.

```swift
// Shared module: the site and the iOS app see the same experiment
enum HeroTest: Experiment {
    case control, shorterSlogan
    static let layer = Layer.homepage
    static let split: [Self: Int] = [.control: 50, .shorterSlogan: 50]
    static let routes: [Route] = [.home]
    static let goal = AnalyticsEvent.signUp
}

var content: some HTML {
    switch variant(HeroTest.self) {                     // exhaustive: every variant must render
    case .control:       Heading("Notes, finally fast")
    case .shorterSlogan: Heading("Fast notes")
    }
}
```

- **Every variant is built.** Each variant is its own cached file at an internal path such as `/_v/hero-test/b/`; visitors keep the normal URL, and the CDN caches each variant separately, with no `Vary: Cookie`.
- **Assignment.** On the server, middleware picks a variant from a stable first-party ID and serves the matching file; on Cloudflare, the adapter generates a small Worker that does the same. Hosts with no edge logic cannot run experiments, and the build says so instead of falling back to client-side swapping.
- **Consent.** Without analytics consent, or with GPC, a visitor gets `control` and no cookie; with consent, a first-party cookie keeps them on their variant.
- **Measurement.** Exposures are logged on the server when a variant is shown, and prefetched or prerendered pages count only once seen (Prefetching and prerendering). Goals are the typed analytics events from action handlers, so they count with JS off. A report on the dev and admin pages shows conversion rates with a sequential test, which stays valid when checked early; exposures and goals can also go to GrowthBook or PostHog through adapters, since GA4 has had no built-in testing since Google Optimize shut down in 2023.
- **Same checks for every variant.** Accessibility, budgets, links and structured data run per variant, and a variant that adds JS needs its own budget.
- **Search engines.** Internal variant URLs carry a canonical to the normal URL, crawlers are assigned like any visitor, and redirect-based tests use 307.
- **Concluding.** `.concluded(winner:)` makes the build warn until the losing variant's code is deleted.
- **App and `AppSite`.** `Experiment` is a shared type, so a signed-in user gets the same variant in the app as on the site, assigned by the server. `AppSite` text slots take variants directly, such as `slogan: .experiment(HeroTest.self, control: "…", shorterSlogan: "…")`. App Store listing tests stay in Apple's product page optimization, linked through campaign tokens.

**Layers.** Experiments declare a layer, and layers decide whether experiments share visitors.
- **Same layer, mutually exclusive.** Experiments in one layer split its visitors, so each visitor is in at most one; use it when they touch the same part of a page.
- **Different layers, independent.** Each layer assigns with its own salted hash of the visitor ID, so membership in one layer says nothing about another.
- **Stable.** Adding an experiment never reshuffles others, and raising a test from 10% to 50% keeps everyone already in it on the same variant.
- **Holdout.** An optional global slice, such as 5%, sees no experiments, which measures the combined effect of everything shipped.
- **Combinations.** Overlapping experiments on one prerendered route multiply its built pages, so the build counts combinations per route. Up to a limit, 8 by default, it builds them all; past it, the build fails and suggests one layer, rendering the route on demand, or narrowing the routes. Experiments on different routes and on on-demand routes do not multiply.
- **Interference.** When overlapping experiments switch the same page section, the build warns and suggests one layer, and the report breaks results down by combination so interactions show.
- **Statistical checks.** A sample ratio mismatch (55/45 on a 50/50 test) is flagged before anyone trusts the result, experiments with several metrics correct for multiple comparisons, and sequential testing keeps daily checks honest.

**Style experiments.** Subtle changes, such as a button's corner radius or an icon, are `StyleExperiment`s that may change only design tokens, which the compiler enforces.

```swift
enum ButtonRadius: StyleExperiment {
    case control, rounder
    static let layer = Layer.homepage
    var tokens: [DesignToken: TokenValue] {
        switch self {
        case .control: [:]
        case .rounder: [.buttonRadius: .px(10)]
        }
    }
}
// In the main stylesheet: :root[data-x-button-radius="rounder"] { --button-radius: 10px; }
```

- **One attribute, not a separate stylesheet.** A separate CSS file would cost a request and break the immutable cache of hashed stylesheets, so every variant's rules go into the main stylesheet, and the HTML differs only by an attribute on `<html>`.
- **Added as the page is served.** Because a style experiment cannot change content, the server or a Cloudflare Worker (`HTMLRewriter`) adds the attribute to the one cached page, so style experiments do not count toward the combination limit and many can stack on a page.
- **Icon swaps.** The sprite already holds both icons; the page carries both `<use>` elements and the attribute hides one with `display: none`, which also removes it from the accessibility tree.
- **Checked.** Each token set goes through the contrast checks (a WCAG A failure fails the build), the budget counts the CSS each experiment adds, and concluding an experiment removes its rules.
- **Honest about power.** Subtle changes have tiny effects, so before an experiment starts the report shows the smallest effect it could detect with the site's traffic and how long that would take.

### Ads

Ads are chosen and rendered server-side by default: house, direct-sold, contextual and server-side bidding providers run with no ad script in the page, and client ad scripts such as Google Publisher Tag are an explicit opt-in per route, contained as below. The docs never present programmatic ads as privacy-respecting, since there is no browser-level privacy layer to rely on.

```swift
AdSlot(.sidebar, size: .fixed(300, 250), label: .sponsored)

Site(ads: .init(
    providers: [                                    // server-side by default
        .house(Collection<Ad>.self),                // your own sold or house ads
        .contextual(.network(apiKey: env.adsKey)),  // server API, page context only
        .prebidServer(url: env.prebidURL),          // server-side bidding
    ],
    client: [                                       // opt-in, per route, contained
        .gpt(networkCode: "1234", routes: [.blog]),
    ],
    fallback: .house
))
```

| Provider | Default | Runs in the browser | Consent for targeting | Notes |
| --- | --- | --- | --- | --- |
| House or direct-sold | Server-side | Nothing: server-rendered HTML | No | Ads are a content collection chosen by page context (route, tags); works with JS off |
| Contextual network with a server API | Server-side | Nothing | No | The server requests an ad with page context only and renders it; which networks offer server APIs needs checking per network |
| Server-side bidding (Prebid Server) | Server-side | The winning creative, in a sandboxed iframe on the ads origin | Only if user IDs are sent | Context only by default; IDs only with consent |
| Client ad scripts (GPT, AdSense) | Opt-in per route | Ad JS, never in the main page | Yes; in the EU through a certified consent tool (TCF) | Contained as below |

**Server-side delivery.** On on-demand routes the server picks the ad and renders it inline. Prerendered pages are cached, so an ad chosen at build would be stale; there the slot is a sandboxed `<iframe src="/_ad/slot/sidebar?…">` whose HTML the server chooses at request time, which keeps the page cacheable and still needs no JS. Contextual and house ads can also be fixed at build when rotation does not matter. Without JS, impressions count when the slot is served; with JS, the loader measures viewability.

**Containment for client ad scripts.**

1. **A separate origin.** Each slot is an `<iframe sandbox>` on a dedicated ads origin that hosts the ad script, so the main page's CSP, `Integrity-Policy` and other headers stay intact. Some networks restrict iframe placement, so each adapter must confirm it is allowed; where it is not, the rules below still apply.
2. **Opt-in per route, never on sensitive pages.** Ads are off by default on routes with actions, sessions or forms, where ad scripts are a credential-skimming risk; enabling them there takes a reasoned override.
3. **Conflicts are flagged.** A route with client ads cannot be cross-origin isolated; if ads run in the main page, CSP and `Integrity-Policy` are relaxed only on those routes and the security report shows it.
4. **No layout shift.** Slots reserve fixed dimensions; an empty slot collapses to a house ad or a styled placeholder.
5. **A performance budget.** Slots load when scrolled near, at low fetch priority, after the page is interactive; Long Animation Frames timing flags ads that block the main thread.
6. **Consent and GPC.** Without consent or with GPC on, client providers switch to non-personalized ads or fall back to house and contextual ads.

**Measurement.** `.adImpression` and `.adClick` are analytics events through the same endpoint and adapters. Impressions count as viewable at half the ad on screen for one second, the industry's standard rule, excluding prefetches and bots. Clicks go through a signed server redirect (`/_ad/click/…`), counted with JS off and protected from becoming an open redirect.

**Plumbing.** `label: .sponsored` is required, as the EU's Digital Services Act and US FTC rules expect, and ad links get `rel="sponsored"`. `ads.txt` and `app-ads.txt` are generated from config (Site plumbing). The TCF stays out of scope; programmatic publishers in the EU use the `.external(cmp)` escape hatch.

## People and programs

Crawlers, feed readers, scripts, assistive tools and AI agents are first-class clients: reading is open and cheap, writing is accountable whoever sends it, and the owner's policy is published in machine-readable form.

**Reading is open and cheap.**

- No content is behind JS, proof of work or CAPTCHAs; the no-JS baseline already serves `curl`, text browsers, screen readers and agents.
- Conditional requests (Caching) make recrawls cheap; heavy crawlers are slowed with `429 Too Many Requests` and `Retry-After`, not blocked.
- Machine-readable surfaces are generated from the types:

| Surface | Source | Status |
| --- | --- | --- |
| JSON-LD | `PageMeta` and page kinds | Built in (Built-in APIs) |
| Sitemaps with image and video entries | Routes and components | Built in (Robots and sitemaps) |
| RSS, Atom and JSON Feed | Collections | Built in (Site plumbing) |
| A Markdown version of each content page | Collection entries, linked with `<link rel="alternate" type="text/markdown">` and served when a client asks for Markdown on on-demand routes | Opt-in |
| `llms.txt` | Collections and routes | Opt-in; a proposed convention, not a standard |
| An OpenAPI description of actions | Action input and failure types | Opt-in, with the API door below |

**Writing is accountable.**

- Write paths apply the same checks to every sender (Spam and abuse): protection is about cost and volume, not guessing who is human.
- Legitimate automation gets a proper door instead of scraping forms: the typed actions already answer JSON, so API keys or bearer tokens (the same mechanism as the iOS app) plus the generated OpenAPI description let programs call them. Keyed callers skip proof of work and get per-key rate limits.
- Later, the same actions can be exposed as tools in an MCP server with the same auth and limits, so one action definition serves forms, JSON clients, the app and agents.

**Policy is the owner's choice.**

- `robots.txt` stays the owner's statement: allow everyone, block AI training crawlers by name, or anything between, each one setting (Robots and sitemaps). The framework imposes no default stance.
- Watch list, not commitments: preference signals that separate search indexing from AI training (Cloudflare's Content Signals in robots.txt and the IETF's AI preferences work), Web Bot Auth (an IETF draft for bots that sign their requests, which could earn verified bots higher limits), and browser-side proposals for pages to declare tools to agents (WebMCP).

## For Swift app developers

Swift app developers need a website and have nothing built for them, so they are the main audience to win (Adoption). The Apple-specific parts ship as a separate package, `skerry-apple`, with two products: `AppDeclaration`, only the `App` type and its parts with no web code and no Foundation, which the iOS app and the shared module import; and `SkerryAppSite`, which the website imports for `AppSite`, badges, banners, `apple-app-site-association`, App Store fetching, Xcode project reading and the Apple-platform pieces. Badge artwork, guidelines and App Store APIs change on Apple's yearly cycle, so the package can ship those updates without bumping the core's version, and blogs and docs sites compile none of it. It is built on the integration hooks through `@_spi(Integration)` before that API is public, which is how the integration API gets designed. The site works like an extension of the app project: it reads what the app already declares, uses its colors, images and translations, and makes the web decisions for them.

### AppSite

`AppSite` builds a finished, accessible site from the app's declaration and a few Markdown files, with no HTML: home, what's new, support, privacy, terms, press kit, App Store badges and a QR code, with the security headers, structured data and budgets already handled.

```swift
let site = AppSite(.main, theme: .clean(accent: .assetCatalog("AccentColor")))
```

- **Xcode.** A scheme runs the site, a `WKWebView` wrapper previews pages in the canvas, and a project template starts a new one.
- **The app's assets.** Asset-catalog colors and images become the theme, and String Catalogs give the site the app's translations.
- **Familiar names, honest HTML.** Layout primitives borrow SwiftUI-like names, such as `Stack(.horizontal, spacing: 12)` and `Grid`, but render plain flexbox and grid; the non-goal on SwiftUI semantics still holds.
- **Pages for shared links.** Each route in `opensInApp` also renders a web page from the shared models, so someone without the app who opens a shared link sees the content and an App Store badge, not a dead end.
- **Errors in app terms.** Each web-specific error says what happened and links to a "web for Swift developers" guide that maps routes to navigation destinations, CSS to modifiers, cookies to a per-site `UserDefaults` sent with requests, cache headers to `URLCache`, `aria-label` to `accessibilityLabel` and CSP to App Sandbox entitlements.
- **Going live.** `swift package skerry deploy setup` publishes through the guided deploys, which steer app sites to Cloudflare or Netlify, cover DNS and HTTPS for a custom domain, and check that `apple-app-site-association` is served over HTTPS without a redirect, the most common universal-link failure (Guided deploys).
- **Nothing to learn first.** Headers, SEO, accessibility markup, image sizes and caching are decided for them; `swift package skerry explain` shows the decisions to anyone who wants to look.

### Customizing it

Each step gives more control, and nobody has to start at the top.

| Step | What the developer does | What stays automatic |
| --- | --- | --- |
| 1. Their own words | Fills typed text slots: titles, slogans, descriptions and section headings | Layout and design |
| 2. A theme | Picks a theme package with templates for each page type and its own look | The content and every framework guarantee |
| 3. Replace parts | Swaps one page or one section for their own Swift code | Every other page |
| 4. Eject | `swift package skerry eject home` copies a theme template into the project to edit freely | Building, checks and headers |
| 5. Write it all | Writes ordinary pages with the same components, such as `AppHero` and `AppStoreBadge` | What every page gets |

```swift
let site = AppSite(.main,
    theme: .aurora(.init(hero: .gradient, density: .compact)),
    copy: .init(
        home: .init(title: "Notes, finally fast",
                    slogan: "Capture anything in under a second",
                    description: "A private notes app for iPhone and Mac."),
        whatsNew: .init(title: "Release notes")
    ),
    pages: [.support: MySupportPage.self],
    sections: [.home(.features): FeatureGrid.self]
)
```

- **Text slots** are typed, can be String Catalog keys, warn past about 60 characters for a title or 160 for a description (search engines cut longer ones), and fall back to the App Store details, so no page is blank.
- **Updates.** Text, theme choices and replaced sections keep receiving theme updates. Ejected templates do not; the build report says so, and `skerry eject --diff` shows what changed in the theme since.

### Themes

Themes are integrations that provide templates and design values for page types, and they are meant for any site, not only `AppSite`.

- **Page types, not site types.** A theme declares the page types it supports, such as app home, blog post, docs page, landing page, portfolio and legal page, each with a typed content model. Every theme gets the same content model, so switching themes changes the look and never what is on the page. `AppSite` is one bundle of page types.
- **Typed options.** A theme declares its settings as a Swift struct, checked when compiling.
- **Child themes.** A theme can build on another and override only some templates or values, so a company can keep its variation of a public theme without copying it.
- **Exported components.** A site's own pages use the theme's components and match it.
- **Design tokens.** Colors, spacing and type use the W3C Design Tokens Community Group format, so values move between design tools, the theme and the app. Its first stable version, 2025.10, is a Community Group report rather than a W3C standard ([announcement](https://www.w3.org/community/design-tokens/2025/10/28/design-tokens-specification-reaches-first-stable-version/)).
- **Held to the integration rules.** Declared scripts only and none by default, budgets, and the accessibility checks, with WCAG A failures fatal. Framework-owned parts, such as the legal links, badge rules and universal-link setup, cannot be dropped.
- **Checked for authors.** A theme's test suite runs its templates against sample content for WCAG A and AA including contrast, dark mode, forced colors, reduced motion, right-to-left text, budgets and screenshot comparisons, and the results show on its gallery page.
- **Found and trusted.** A shared Swift Package Index keyword (`skerry-theme`) and a gallery site, built with Skerry, that previews each theme with the visitor's own content. Every theme states its license, and its fonts and icons are tracked in the lockfile.

### App promotion

The app is declared once in the shared module, and the site generates what promoting it needs.

```swift
extension App {
    static let main = App(
        appStoreID: 1234567890,
        project: .xcode("Notes.xcodeproj", target: "Notes"),   // optional: read the rest from the app project
        platforms: [.iOS, .macOS], appClip: "com.example.notes.Clip",
        opensInApp: [.note, .sharedFolder]
    )
}

struct HomePage: PrerenderedPage {
    var meta: PageMeta { PageMeta(app: .main) }     // Smart App Banner and SoftwareApplication JSON-LD
    var content: some HTML {
        AppHero(.main)
        AppStoreBadge(.main, campaign: .homepage)
    }
    static func load(_ route: Route, in context: PrerenderContext<Route>) -> HomePage { HomePage() }
}
```

| Output | Details |
| --- | --- |
| `apple-app-site-association` | Universal links from typed routes, so renaming a route updates the file; App Clips, Handoff (`activitycontinuation`) and `webcredentials` for passkeys |
| Smart App Banner | `apple-itunes-app` with an `app-argument` deep link to the matching screen |
| Official badges | Localized App Store and Mac App Store badges, with Apple's size and spacing rules built into the component |
| QR code | An SVG made at build that points desktop visitors to the App Store, with no JavaScript |
| App Store details | Icon, screenshots, price, minimum OS, version, release notes, rating, supported devices and languages from the public iTunes Lookup API, read by the fetch command and cached in the lockfile, since Apple limits it to about 20 calls a minute ([Apple](https://performance-partners.apple.com/search-api)) |
| What's new and RSS | From App Store release notes or `CHANGELOG.md` |
| Device-framed screenshots | Apple's marketing guidelines ask for its own product bezels in marketing, websites included, used as-is: no shadows, reflections, cropping, tilting or animation, copy beside rather than over the device, only the latest devices the app supports, at least 200 px tall, and real app UI on screen. The component composites with libvips and enforces those rules; the artwork license covers App Store apps while the developer is a program member ([guidelines](https://developer.apple.com/app-store/marketing/guidelines/)) |
| `SoftwareApplication` JSON-LD | Operating system, category, price and screenshots through the generated schema.org types; the App Store rating is opt-in until Google's review-markup rules are checked |
| App Store Connect URLs | The privacy policy, support and marketing pages, validated at build; the privacy policy draws on the privacy registry (Legal documents) |
| Press kit | Icon, screenshots and a fact sheet, with a zip download |
| Campaign links | Provider and campaign tokens, so App Store Connect reports which page led to a download without tracking visitors |
| Offer codes and custom product pages | Redemption links and per-campaign product page links |
| In-app events | Cards or pages linking to the App Store event pages |
| TestFlight | A beta badge for the public TestFlight link |
| Mac apps sold directly | A Sparkle `appcast.xml`, a download page for the notarized build and version history |
| Android, optional | `App(playStoreID:)` adds `assetlinks.json` and Google Play badges |

- **No platform guessing on prerendered pages.** All badges and the QR code are shown; on-demand pages may use `Sec-CH-UA-Platform` to order badges, never to hide one.
- **Translations follow the store.** Localized App Store details feed the `hreflang` pages, so each language matches that country's listing.

**`apple-app-site-association` formats.** The current format (iOS 13 and later, and macOS) uses `appIDs` and `components`, which match paths, query items and fragments and mark exclusions with `exclude`; the old format (iOS 9 to 12) uses `"apps": []` with `appID` and a `paths` list. The build writes the current format only, and adds the old keys automatically when the app's `MinimumOSVersion` is below iOS 13; raising the deployment target drops them at the next build. `paths` cannot match query items or fragments, so a route that depends on them gets a broader old-format pattern and a warning that iOS 12 devices will open more URLs in the app than intended. Since iOS 14, devices fetch the file through Apple's CDN, so changes take time to arrive; the deploy check says so, and the dev guide covers `?mode=developer` for testing without the cache.

**Reading the app project, optionally.** `project:` fills the declaration from the app instead of typing it twice. Explicit values in `App(...)` win, and every value read appears in the build report.

| Source in the app project | What the site gets |
| --- | --- |
| Bundle ID, display name, `CFBundleShortVersionString` | The declaration, and the version for what's new |
| `MinimumOSVersion`, `LSMinimumSystemVersion`, device family and required capabilities | "Requires iOS 17 or later" and compatibility, on the page and in `SoftwareApplication` |
| The Associated Domains entitlement | A check both ways: each claimed domain serves a correct `apple-app-site-association`, and each universal-link route is one the app claims |
| `CFBundleURLTypes` and `NSUserActivityTypes` | Deep-link arguments for the Smart App Banner, and Handoff |
| Usage descriptions such as `NSCameraUsageDescription` | A "permissions the app asks for" list in the privacy policy, in the app's own words |
| `PrivacyInfo.xcprivacy` | Compared with the site's privacy registry and the App Store privacy details; differences are warnings |
| AppIcon, AccentColor and String Catalogs | The icon, theme colors and site languages |

Plists, entitlements, `.xcprivacy` files and String Catalogs are read directly. Apps that generate `Info.plist` from build settings need `xcodebuild -showBuildSettings -json`, which runs only on macOS, so the fetch command reads them and saves the result in the lockfile, and Linux CI still builds.

**Other Apple-platform pieces.**

| Feature | What the site does |
| --- | --- |
| Apple Pay on the web | Serves the merchant domain verification file from config |
| Apple Wallet passes | Serves `.pkpass` with the right type and the official "Add to Apple Wallet" badge, plus typed routes for the PassKit web service (device registration and pass updates) |
| App Store Server Notifications V2 | A typed webhook route that verifies Apple's signature before the handler runs; App Store Server API lookups, such as subscription status, through an integration |
| Subscriptions | Links to the App Store's subscription management, and a support page on refunds and cancelling |
| Sign in with Apple on the web | Return URLs and domain setup checked against the service ID |
| MapKit JS | The server signs short-lived map tokens, so no long-lived key reaches the page |
| Accessibility Nutrition Labels | The developer's own declarations, read at the fetch stage from the App Store Connect API's `accessibilityDeclarations` (per device family, with fields such as `supportsVoiceover`), with a team API key, and shown beside the site's accessibility statement. There is no public read API, so this works only for the developer's own apps |
| Prices and in-app purchases | From the App Store Connect API at the fetch stage, with a team API key: subscription prices per territory (`/v1/subscriptions/{id}/prices`) and in-app purchase price schedules, with price points and territories included |

### Open-source projects

Open-source apps and packages have more to show, and most of it is already in the repository. `source:` reads it at the fetch stage and caches it in the lockfile, so builds stay offline. This lives in the core package, since any open-source project wants it, not only apps.

```swift
static let main = App(appStoreID: 1234567890, source: .github("example/notes"))   // or .gitlab, .codeberg, .sourcehut
```

| From the repository | On the site |
| --- | --- |
| `LICENSE` | The license by its SPDX identifier, linked, and "Free and open source" beside the badges |
| Releases and tags | Downloads from GitHub Releases, version history, and what's new when there is no App Store listing |
| `FUNDING.yml` | A sponsor section (GitHub Sponsors, Open Collective, Liberapay), plus a `funding.json` manifest and `/.well-known/funding-manifest-urls` from the FLOSS/fund standard |
| `CONTRIBUTING.md` and `CODE_OF_CONDUCT.md` | A get-involved page with good-first-issue links and the translation platform, such as Weblate or Crowdin |
| `SECURITY.md` | The contact in `security.txt` |
| Contributors | A thanks page with public names and avatars only, a way to opt out, and nothing fetched in visitors' browsers |
| Build instructions | A build-from-source page from a README section or a dedicated file |
| The project | `SoftwareSourceCode` JSON-LD (repository, license, language) linked to `SoftwareApplication` |

- **More ways to install:** a Homebrew cask command with a copy button for Mac apps, EU alternative marketplaces such as AltStore PAL as an extra option beside the App Store badge, and TestFlight public betas.
- **No live counters.** Stars and download counts are read at build and shown as of a date, with no third-party script per visit.
- **Any code host.** GitHub, GitLab, Codeberg (Forgejo) and SourceHut go through a small `SourceHost` provider protocol; hosts without an API fall back to reading files.
- **Licenses checked together.** The build warns when the site's assets or a theme's fonts carry a license that does not fit their use, using the same records as fonts and icons.

### Website essentials

Small sites, app sites included, need a few more pieces, each built from existing parts.

| Feature | What the site does |
| --- | --- |
| `/.well-known/security.txt` (RFC 9116) | Generated from config, with a build warning before its required expiry date |
| Accessibility statement | Generated from the accessibility check results; the EU Accessibility Act has applied to some services since 28 June 2025 |
| Imprint (Impressum) | Part of the legal documents, required for German and Austrian sites |
| Contact and support form | Uses the spam checks and sends through an email provider integration, with a `mailto:` link as the no-JS fallback |
| Waitlist and coming-soon mode | A signup form before launch, and a pre-order badge once there is one |
| News and blog | Release posts with RSS, sharing the what's-new data |
| Testimonials and press quotes | A component that follows Google's review-markup rules, or leaves the markup out where they do not allow it |
| Search | The Pagefind integration |
| Language picker | Generated from the site's languages and `hreflang`, with no JavaScript |

## Deployment targets

The build writes one host-neutral deployment manifest, and an adapter turns it into the files each host expects; a fully static site deploys anywhere, and only on-demand routes need a host that can run Swift.

```swift
let site = Site(adapter: .vercel)  // or: swift package skerry build --target netlify
```

The manifest lists every route with its rendering mode, the headers and cache policy per route (Caching, Security headers), redirects and rewrites, and the asset files. Each adapter maps what its host supports and the build prints what it could not map, as it already does for headers on static hosts.

| Target | Headers and redirects | On-demand routes | Phase |
| --- | --- | --- | --- |
| Any static host (GitHub Pages, S3) | None: CSP falls back to `<meta>`, redirects become meta-refresh pages | Not supported; the build fails if any route's page is an `OnDemandPage` | 1 |
| Container (Fly.io, Cloud Run, Render, Railway) | Served by the Hummingbird binary | The same binary; the adapter writes a Dockerfile with a fully static Linux binary (static Linux SDK) on a minimal base image | 1 |
| Netlify | `_headers` and `_redirects` | No Swift functions: a rewrite in `_redirects` proxies on-demand paths to a container or Lambda | 1 for static, 2 for proxying |
| Cloudflare Pages | `_headers` and `_redirects` (same format as Netlify) | Proxied to a container or Lambda, as on Netlify | 1 for static, 2 for proxying |
| Vercel | Build Output API: `.vercel/output/config.json` routes and headers | A Swift function through the Build Output API's custom runtime, following community precedent (swift-vercel); needs verifying | 1 for static, later for functions |
| AWS Lambda with S3 and CloudFront | CloudFront response headers and redirect rules | Hummingbird Lambda on the Swift AWS Lambda runtime | Later |

**Hybrid by default.** Prerendered pages always go to the host's CDN as static files, and only on-demand routes, actions and SSE reach Swift, through a function or a proxy rule. SSE needs a long-lived connection, so on function hosts with short time limits the build warns that live updates need the container or proxy route.

**Cache headers by kind.** Prerendered and on-demand routes differ in cache headers (`public, max-age=0, must-revalidate` with an `ETag`, against `private, no-cache`). In production, `SiteServer(site:prebuilt:)` serves prerendered routes, hashed assets, `robots.txt`, the sitemap and `404.html` from the built `dist/`, with ETags and `Last-Modified` from the build's page index, and renders only on-demand routes, so the server and static hosts serve the same bytes; it refuses to start without a build. The development server still renders every route per request.

**Images stay build-time.** The `Image` pipeline already produces every size at build, so adapters do not use host image services (Vercel Image Optimization, Netlify Image CDN); an opt-in can come later for remote images.

Host file formats and runtime support here are from memory and change often; each adapter should be checked against the host's current docs before it ships.

### Guided deploys

Most Swift developers have never deployed a website, and free hosts have traps they would not know to check, so deploying is a guided command, not only documentation.

```bash
swift package skerry deploy setup cloudflare
```

- **Build in GitHub Actions, upload the result.** Netlify, Vercel and Cloudflare's build machines do not include Swift, and installing it per build is slow and fragile. The command writes a GitHub Actions workflow with the SwiftPM cache, the host's configuration files through its adapter, the list of secrets to add with links to the settings pages, and a custom-domain walkthrough covering DNS records and HTTPS.
- **Which host.** Free tiers and terms change, so the guide shows the date it was last checked. As of 2026-10-21:

| Host | Headers and redirects | Commercial use on the free tier | Free limits | Deploy from Actions | Recommendation |
| --- | --- | --- | --- | --- | --- |
| Cloudflare (Workers static assets, or Pages) | `_headers` (100 rules) and `_redirects` (2,000 static, 100 dynamic) | No ban found; free properties may not process credit card data ([terms](https://www.cloudflare.com/terms/)) | Unlimited static requests, 20,000 files of up to 25 MiB, 500 Pages builds a month | `cloudflare/wrangler-action` with an API token and account ID | **The default.** New work goes to Workers static assets, which reads the same files |
| Netlify | `_headers` and `_redirects`, or `netlify.toml` | No restriction found ([agreement](https://www.netlify.com/legal/self-serve-subscription-agreement/)) | 300 credits a month: about 15 GB of bandwidth, and 15 credits per production deploy | `netlify deploy --dir dist --prod --no-build` with a token and site ID | A good second choice; the bandwidth budget is the catch |
| Vercel | `vercel.json`, 2,048 routes per deployment | **No**: Hobby is "non-commercial personal use only", which includes advertising a product ([fair use](https://vercel.com/docs/limits/fair-use-guidelines#commercial-usage)) | 100 GB transfer, 1 million requests | The Vercel CLI with a token, org ID and project ID | Personal sites only |
| GitHub Pages | **None**: no headers and no server-side redirects | Restricted: not for running an online business ([limits](https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits)) | 1 GB site, 100 GB a month | `actions/deploy-pages` with no secrets | The quickest start for personal and open-source sites; headers fall back to `<meta>`, which cannot carry HSTS, `frame-ancestors` or reporting |

- **Universal links decide between them.** Apple's current docs require only HTTPS with a valid certificate and no redirects for `apple-app-site-association`, without naming a content type ([Apple](https://developer.apple.com/documentation/xcode/supporting-associated-domains)), but older guidance expects `application/json`, so the adapters set it wherever a host allows. GitHub Pages serves the extensionless file as `application/octet-stream` and cannot change it, so for app sites the guide steers to Cloudflare or Netlify and the deploy check warns on GitHub Pages.
- **Sites under a path.** A GitHub Pages project site lives at `https://user.github.io/repo/`, so its URL carries a path: `Site(url: "https://user.github.io/repo")`. Routes, asset `href`s and redirects stay relative to the site's root, and `dist/` keeps those paths, since it is the folder served at `/repo/`; the framework adds `Site.basePath` (`/repo`) wherever it writes a URL path, in links, assets, `srcset`, the font stylesheet (relative URLs), `Location` headers, `_headers`, `_redirects`, robots rules and the report endpoint, while canonicals, the sitemap and JSON-LD use the full URL. The server answers only under the path, and `preview` and `dev` serve the build there. robots.txt only works at the origin's root, so a build under a path with robots rules warns to merge them into that file. Hand-written CSS that names `/_skerry/…` is the site's to keep relative.
- **Checking the live site.** `swift package skerry deploy check https://example.com` fetches the deployed site and reports in plain language: HTTPS and the HTTP redirect, whether the security headers actually arrived, redirects, `apple-app-site-association` served over HTTPS without a redirect, `security.txt` and the legal pages, and the custom domain's certificate. It catches what the build cannot see, such as a host ignoring a configuration file or DNS that is not finished.
- **Server hosting.** Free hosting for a running Swift server is rare and changes often, and Netlify and Vercel functions do not run Swift. The guides recommend staying static where possible, which an app site almost always can; for real server needs they give the Docker image with guides for container hosts:
  - **Google Cloud Run**, the default: a monthly free allowance (2 million requests and 180,000 vCPU-seconds on request-based billing) that needs a billing account, and it scales to zero ([pricing](https://cloud.google.com/run/pricing)).
  - **Render**'s free web services sleep after 15 minutes without traffic and take about a minute to wake ([Render](https://render.com/docs/free)).
  - **Fly.io** no longer has a free tier for new organizations; its smallest machine costs about $2 a month ([Fly.io](https://docs.fly.io/about/pricing)).
  - **Koyeb** documents one free instance per organization that scales to zero, but its pricing page does not list it, so it is to be confirmed.

## Environment

Configuration is a declared, typed schema. Phase 1's `Env` already reads environment variables once at startup, reports every missing or malformed value together and exits, and keeps `Secret` values out of every response; this section extends it. The design follows the user's earlier Astro integration, `env-sync`, which generated types, `.env.example` and VS Code snippets from Astro's `env.schema`. In Swift the config type is itself the schema, so no type declarations are generated, but the rest carries over.

```swift
struct SiteEnv: EnvConfig {
    /// The public origin, used for canonical URLs and the sitemap.
    @EnvField("SITE_URL", default: "https://example.com") var siteURL: URL                 // public
    @EnvField("STAGE", default: .production) var stage: Stage                               // an enum: allowed values listed

    @EnvField("SESSION_KEY", scope: .server, dev: .generate(.randomBytes(32, encoding: .base64)))
    var sessionKey: Secret

    @EnvField("NEWSLETTER_API_KEY", scope: .server, optional: true,
              dev: .external(signup: "https://newsletter.example/keys"))
    var newsletterKey: Secret?
}
```

- **A declared schema.** Fields are property wrappers, not macros, so the key, type, scope, default, allowed values and doc comment of each field exist without running the site; the reader, the checks and the generators all use the one declaration.
- **Scopes checked when compiling.** `ServerEnv` (runtime, server only), `BuildEnv` (read during the build) and `PublicEnv` (allowed in islands and client code): an island that reads a server value does not compile, and a static site using `ServerEnv` gets a warning, since it has no runtime.
- **Richer types.** Enums, ranges, URLs with a required scheme, durations and lists, each with a clear message for a bad value.
- **Generated files.** `.env.example` with each field's description and a `[scope] [type]` line, required or optional, allowed values and default; VS Code snippets for `.env` autocomplete with hover text; the Xcode scheme's environment variables with non-secret defaults filled and secrets left blank, since Xcode does not read `.env` files; and a configuration reference page for the docs. SwiftPM build plugins cannot write into the project, so `swift package skerry env sync`, a command plugin, writes them, only when something changed; the dev server warns when they are out of date, and CI runs `env check`, which fails instead of writing.
- **Checks.** `swift package skerry env check --stage production` validates a deployment's values without starting the server, and `deploy setup` lists the secrets the host needs with links to where they go (Guided deploys).
- **Stage files.** `.env.development` and `.env.development.local` are read only in development, never in release builds, and the build fails if any `.env` file would land in `dist/`.
- **Secret managers.** 1Password, Doppler and the cloud providers' secret stores through integrations.
- **Built on Apple's `swift-configuration`** (2025), which reads environment variables, files and other providers and handles secrets, if it proves mature enough; `Env` then becomes a typed schema over it rather than its own reader.

**Generated development values.** A fresh clone runs with no setup.
- **Generators.** Random bytes (base64 or hex), UUIDs, passwords, P-256 and Ed25519 signing keys in PEM, and a free local port, from the system's cryptographically secure generator, cover session and CSRF keys, the proof-of-work key and the Example IdP's signing keys.
- **Generated once.** The first `env sync` or dev-server start writes them to `.env.development.local` and reuses them, so sessions and signed cookies survive restarts; `env sync --regenerate SESSION_KEY` replaces one.
- **External keys.** Keys from outside services are marked `.external(signup:)`, so the first run lists what is missing and where to get it. An optional external key can stay unset in development, and its feature turns off with a note: analytics does not send, and the newsletter form logs instead of subscribing.
- **Tests.** `SkerryTesting` gives each test values from a fixed seed, so runs are reproducible.
- **Never in production.** Generated values start with `dev_`, like Stripe's `sk_test_` keys, so a leaked one is recognizable, and `env check --stage production` and server startup refuse any `dev_` value outside development. Release builds never read `.local` files, the first `env sync` warns if `.env*.local` is not git-ignored and offers to add it, and `.env.example` shows `# generated in development` instead of a value.

## Middleware and auth

Middleware runs after the URL resolves to a `Route`, so rules are written against route cases, and what it learns reaches loaders and actions as typed context values.

Order for an on-demand request:

1. Hummingbird middleware: logging and compression.
2. Route resolution: the URL becomes a `Route` case, or a 404.
3. Skerry middleware: sees the `Route` and can set typed values such as `context.user`, redirect, or throw `PageError.unauthorized`.
4. The page's `load`, or the action handler, reads those values from `RequestContext`.
5. Render and send, with cache and security headers for the route (Caching, Security headers).

Auth is not built in. It is composed from `Session` and middleware, and an action declares what it needs, for example `.requires(.signedIn)`; a failed check becomes a typed `unauthorized` failure that islands handle like any other. Prerendered routes skip steps 1 and 3 at build time, so any route whose middleware needs a request must be `.onDemand`, and the build checks this.

Signing out sends `Clear-Site-Data: "cache", "cookies", "storage"` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Clear-Site-Data)) from `Session.signOut()`, so cookies, storage and cached pages, including the back/forward cache in current Firefox, are cleared in one response.

### CSRF for shared web and app actions

CSRF protection follows how a request is authenticated, not which client sent it: browsers attach cookies to cross-site requests automatically, native apps do not, so one action can serve both safely.

| Client | Credential | CSRF exposure | Defense |
| --- | --- | --- | --- |
| Web (forms, enhancers, islands) | Session cookie with the `__Host-` prefix, `HttpOnly`, `Secure`, `SameSite=Lax` | Yes | A per-form token tied to the session, plus the `Origin` and `Sec-Fetch-Site` checks (Security headers) |
| iOS app | Bearer token in the `Authorization` header, kept in the Keychain | No: a hostile page cannot make the browser attach that header | No CSRF token; short-lived access tokens with rotating refresh tokens |
| App web views (WKWebView showing site pages) | Cookies | Yes: it is a browser | Same as web |

The app gets its tokens through a standard sign-in flow (OAuth with PKCE through `ASWebAuthenticationSession`, Sign in with Apple, or passkeys) exchanged for an access and refresh token pair.

**The one rule.** A request is exempt from CSRF checks only because it authenticates with a bearer token, never because it claims to be the app: a user-agent or a custom "app" header proves nothing. The rule is a type, so the wrong path cannot be written:

```swift
enum Auth {
    case anonymous
    case session(Session, csrf: CSRFVerified)  // only constructible after the check
    case bearer(AccessToken)
}
```

- **Both credentials present.** A request with a bearer token and a session cookie authenticates with the bearer token only; the cookie is ignored for auth, so credentials cannot be mixed to skip a check.
- **One handler, three responses.** Form posts get a redirect, enhanced requests an HTML fragment, app calls JSON (Sharing code with Swift apps). Content negotiation picks the format; the credential alone decides CSRF.
- **Login forms carry a token too**, issued before any session exists, so an attacker cannot sign a victim into the attacker's account. The token rotates at sign-in, which also prevents session fixation.
- **Enhancers and islands** send the token in a header on same-origin `fetch` calls, backed by `Sec-Fetch-Site: same-origin`.
- **No token storage.** The token is an HMAC of the session ID, checked without a database lookup.
- **GET stays safe.** Actions are POST-only by construction; the route enum has no state-changing GETs.
- **No CORS for the app.** Native apps do not need it; credentialed CORS is never enabled to make the app work.
- **Anonymous app actions**, such as subscribing without an account, carry no credential, so CSRF does not apply; abuse is handled with rate limits, optionally Apple's App Attest, and `Idempotency-Key` for safe retries.
- **Signing a web view in** uses a one-time sign-in link requested by the app, never a bearer token copied into a cookie.
- **Signing out.** The web clears its session with `Clear-Site-Data` and the app revokes its refresh token; signing out everywhere revokes both.
- **Tests.** `SkerryTesting` asserts on every action that a cookie-authenticated POST without a token is rejected and a bearer-authenticated call without one is accepted.

## Integrations and extensibility

Anything can be added to Skerry and everything it produces can be read, but a guarantee can only be weakened by a named override with a reason, which the build report lists.

| Level | What is in it | How it is exposed |
| --- | --- | --- |
| **Open** | Components, middleware, content loaders, deployment adapters, font and icon providers, analytics and ad adapters, consent and spam-protection backends, cache providers, database drivers, and integrations | Public protocols. The built-in versions conform to the same protocols, with no special access |
| **Configurable, with named overrides** | Security headers and CSP, budgets, accessibility severity, the browser floor, cache policy, CSRF, sanitizing | Typed settings. Weakening a default takes a named override with a reason, such as `.override(.cspInlineStyles, reason: "…")`; like `EscapeHatches.txt`, every override is in the build report and shows up in review when it changes |
| **Readable** | The route table, page index, asset manifest, consent registry, budget results, headers and CSP per route, the build report as JSON, and the generated sources | Stable data formats and `SkerryTesting`. `swift package skerry explain .post(slug:)` prints everything the framework decided for a route |
| **Closed** | Escaping, rendering order, CSP hash computation, the island loader's integrity checks, and the format of the generated route code | Swift's `package` access level, shared across Skerry's modules without becoming public API. The only ways around it are `RawHTML(unsafe:)` and `import Elementary`, both allowlisted |

The open and readable levels are semver-stable: CI runs `swift package diagnose-api-breaking-changes`, and unsettled APIs ship behind `@_spi(Experimental)` until they settle. Extensions get the same checks as built-in code: a custom component, integration or provider's markup goes through the same axe checks and WCAG severity policy, with no exception for WCAG A failures.

### Integrations

An integration is a SwiftPM package passed to `Site(integrations:)` as a value, like an Astro integration but typed. Nothing is discovered or loaded at runtime, so a missing or misconfigured integration is a compile error, and hooks run in the order the site lists them.

```swift
struct Math: Integration {
    // The most it could ever add, known before any of its code runs. The lockfile pins this.
    static let envelope = Envelope(
        routes: [],
        scripts: [.bundled("katex.js", sha384: "…"), .bundled("mhchem.js", sha384: "…")],
        stylesheets: [.bundled("katex.css", sha384: "…")],
        origins: []
    )

    // Runs during the build, after content loads. It chooses from the envelope.
    func contributions(_ build: BuildContext) async throws -> Contributions {
        let pages = build.pages.filter { $0.content.contains(.math) }
        guard !pages.isEmpty else { return .none }
        let chem = pages.contains { $0.content.contains(.chemistry) }
        return Contributions(scripts: chem ? .all : [.named("katex.js")], on: .pages(pages))
    }
}

let site = Site(integrations: [Math(), Pagefind().scripts(on: [.home, .search, .post])])
```

**Declared, not injected.** An integration declares an envelope, the most it could ever add, and chooses from it at build time.

| Declaration | What the framework does |
| --- | --- |
| A route: name, path, page type and rendering mode | Adds it under the integration's own enum, such as `Pagefind.Route.search`, so links to it are type-checked. A path that collides with a site route or another integration's, or a page type that does not match its rendering mode, fails the build |
| A bundled script with a hash | Hashes the file from the integration's package at build and fails on a mismatch. The script gets a CSP hash on the pages that use it, `integrity` and Integrity-Policy coverage, a share of the page's budget, and entries in the privacy report and the consent registry |
| A remote script with a hash | Treated as a third-party resource: downloaded and self-hosted by default, proxied, or loaded directly with its origin added to CSP, with its integrity hash enforced in every mode |
| A script generated at build | Declared by name, since its hash is not known in advance. The build computes the hash for CSP and the build report; the lockfile pins the integration's version instead of the hash |
| Which pages | An integration cannot see the site's `Route` enum, so it selects pages by type: all pages, pages conforming to a protocol, or prerendered pages. The site narrows that with its own typed routes. Scripts apply to no pages until something selects them |

There is no `injectScript` and no raw HTML: scripts arrive only through declarations or islands, raw markup goes through the `EscapeHatches.txt` allowlist like site code, and header and CSP changes are typed additions, never a replaced policy.

**When each thing is decided.** Each kind of contribution has a last stage at which it can change.

| Stage | What an integration can decide | Why it is fixed after that |
| --- | --- | --- |
| Compile time | The envelope, and each route's shape: name, typed parameters and page type | Typed routes must exist before the site compiles; the set of pages can still vary |
| Fetch (`swift package skerry fetch`), the only stage with network access | Remote data such as a CMS's redirect list, and remote scripts with their hashes | Results go into the lockfile, so builds are offline and reproducible |
| Start of the build, with content loaded | Which declared routes exist and their pages, and which scripts, origins and headers apply | Per-page CSP hashes and preloads are written into each page |
| While a page renders | Which of its declared scripts that page needs | Each page has its own CSP |
| After the build | Declared files only, such as a search index, feeds or deploy manifests | Pages are written, so no new routes or scripts |
| On-demand requests | Headers and middleware values within the envelope | A response's CSP is computed per request, but only from declared hashes |

- **Ordering.** Within a stage, integrations run in list order. Later ones can read what earlier ones contributed but not change it, so a sitemap integration sees routes Pagefind added, and conflicts fail the build.
- **Upgrades show their changes.** The lockfile records each integration's envelope. When an update starts adding a script to every page or a new remote origin, the build stops and shows the difference until it is accepted.
- **Hooks can do only what was declared.** Choosing anything outside the envelope fails the build, and the build report lists what each integration chose, such as "Math: katex.js on 14 pages".
- **What does not carry over from Astro.** Vite plugins have no equivalent, and code generation needs the integration's own SwiftPM build plugin, since only build plugins can generate sources.
- **Built up from extension points.** Each extension point ships in its own phase (font providers in phase 2, cache providers and database drivers in phase 3b, content loaders in phase 4). The integration hooks exist from phase 2 as `@_spi(Integration)`, used only by first-party packages (Pagefind, the themes and `skerry-apple`), and become the public `Integration` protocol after phase 5, once those real integrations show what the hooks need.

### Official integrations

The official set stays small, because each one is maintained on Skerry's release schedule. An integration is official only if almost every site needs it, if getting it wrong is a security or privacy risk, or if it proves an extension point the design depends on. Everything else is community-made, with a verified mark for integrations that pass the same checks.

**First wave, alongside the phases that need them.**

| Integration | Why official |
| --- | --- |
| Pagefind search | Most docs and blog sites need it, and it is the first real test of the integration API |
| Syntax highlighting at build, on SwiftTreeSitter with a small HTML emitter and bundled grammars and highlight queries | Every docs site needs it, and it has to stay zero-JS. SwiftTreeSitter builds on Linux; Splash covers only Swift and has not changed since 2022, and Highlightr needs JavaScriptCore on Apple platforms |
| Math as MathML | Usually client-side JavaScript; rendering at build keeps the zero-JS promise (below) |
| Video and social embeds (YouTube, Vimeo, Mastodon, Bluesky) | Privacy: a placeholder until the visitor clicks, or posts rendered on the server, so no third-party script loads unasked |
| Deployment adapters: Cloudflare, Netlify, Vercel, GitHub Pages, Docker, Cloud Run | The guided deploys depend on them (Deployment targets) |
| Email: SMTP and one or two API providers, such as Postmark, Resend or Amazon SES | Contact forms and email links, with credentials handled once and correctly |
| Analytics: Plausible, Umami, and GA4 in both modes | Server-side by default is a design promise the adapters must keep |
| A DocC loader that renders DocC's RenderNode JSON with the docs theme, and OpenAPI reference pages from the spec `swift-openapi-generator` uses | Ties the docs product to Swift tools no other framework has (Docs site) |
| OpenTelemetry through `swift-otel`, and `swift-log` | Standard across Swift server projects |
| Redis or Valkey caching; Postgres and SQLite drivers | Route caching and Databases assume them |

**Second wave, after phase 3.**

| Integration | Why official |
| --- | --- |
| Sign-in: an OIDC client, passkeys, Sign in with Apple | Security-critical, and the Example IdP exercises them |
| Payments: Stripe checkout and signed webhooks; Paddle or Lemon Squeezy for Mac app licenses | A wrong webhook signature check is a real vulnerability |
| Spam checks: Turnstile, hCaptcha, an Akismet-style classifier, IP reputation | They plug into `SubmissionCheck` |
| Content sources: WordPress (also a migration path), Contentful, Sanity, Notion | The most requested sources, and they shape the loader API |
| Translation sync: Weblate and Crowdin, reading and writing String Catalogs | Fits the app developer story |

`skerry-apple` and the themes, the docs theme included, are separate packages. Most CMS sources, newsletters, comment systems, image CDNs and other single-vendor integrations are left to the community.

**Math.** The output is Presentation MathML, the MathML Core subset browsers implement; Chrome and Edge 109 joined Firefox and Safari in January 2023, and MDN lists it as Baseline widely available, so it renders natively with no JavaScript, and screen readers read it (VoiceOver directly, NVDA through MathCAT).
- Content MathML is not emitted by default, since no browser renders it; the TeX source is kept in `<semantics>` as `<annotation encoding="application/x-tex">` for copying and tools, and Content MathML is an option for sites that serve math software.
- A math font such as STIX Two Math or Latin Modern Math goes through the Font API behind `font-family: math`.
- Below a floor with MathML Core, the fallback is HTML and CSS rendering with the MathML hidden for screen readers, as KaTeX outputs.
- **The converter is the math-core CLI, used as an external binary like lightningcss** ([math-core](https://github.com/tmke8/math-core), MIT). It targets MathML Core directly, releases about monthly (v0.9.0, October 2026), and ships prebuilt binaries for macOS arm64 and Linux x86_64 and arm64. It is still in development and does not cover every KaTeX command, so the version is pinned and a contract test checks TeX inputs against expected MathML. No Swift converter exists: SwiftMath and LaTeXSwiftUI render images on Apple platforms, and MathJaxSwift runs MathJax in JavaScriptCore. A Swift port of Temml (MIT, KaTeX-derived, roughly 10,000 to 13,000 lines, much of it symbol tables) stays a later option if the binary becomes a problem.

**Mermaid goes through the JavaScript bridge.** It needs a browser-like environment to render, so it renders at build through the bridge with a headless renderer, cached by diagram; that makes it the heaviest bridge user and a good test of the worker pool. A Swift diagram renderer stays a later option.

### JavaScript bridge

An official, opt-in package, `skerry-js`, lets integrations use JavaScript-only tools (Mermaid, Shiki, Temml, KaTeX, Satori, PostCSS plugins, and bundling a site's own scripts that import npm packages) through one shared, locked-down child-process pool, instead of each integration starting its own.

```swift
// An integration declares what it needs from npm in its envelope
static let envelope = Envelope(js: [.package("temml", "0.14.0", sha512: "…")])

// and calls it with typed, Codable requests and responses
let mathML: String = try await context.js.call("temml", "renderToString",
                                               TeXInput(source: tex, displayMode: true))
```

- **A worker pool.** A few long-lived workers run for the whole build and take batched JSON requests over standard input and output, so integrations share them and no call pays a runtime's startup.
- **Runtimes.** Bun by default, since it starts fast, runs TypeScript directly, bundles and installs quickly; Node is supported, and its permission model can confine the workers, which Bun cannot. The runtime is a typed setting.
- **Package managers, never npm.** Bun installs for the Bun runtime; with Node, pnpm is preferred and Yarn supported. npm runs every dependency's install scripts by default, the main way npm supply-chain attacks spread, so if only npm is found the build stops and names Bun or pnpm. The runtime and the package manager are separate settings.
- **Install scripts off.** Bun runs dependencies' scripts only when they are trusted and pnpm 10 blocks them by default; Yarn's are turned off explicitly. An integration that truly needs one, such as a native build step, declares it in its envelope, and the build report lists it.
- **Frozen, pinned installs.** Packages install only in the fetch command, into `.skerry-build/js/`, never into the developer's project, pinned in a lockfile with integrity hashes. Outside the fetch command installs never change it (`--frozen-lockfile` for Bun and pnpm, `--immutable` for Yarn), so CI fails instead of resolving new versions. The package manager's version is pinned through the `packageManager` field and installed by the bridge, not left to Corepack, which Node is phasing out of its default install.
- **A minimum release age.** Where the package manager supports it, versions published only days ago are refused by default, overridable per package, which avoids most compromised releases before they are caught; which versions of pnpm and Bun support it is to be checked.
- **Offline and without secrets.** Builds give the workers no network and no environment variables, so no `Env` secret reaches npm code; on Node, permission flags also limit file access to the worker's own folder.
- **Cached by input,** like images, so unchanged content never calls JavaScript again.
- **No special treatment for output.** HTML, SVG, CSS or bundles from a worker go through the same escaping, CSP hashes, budgets and accessibility checks as Swift output, and an integration still cannot add scripts outside its envelope.
- **Clear when missing.** Without the chosen runtime or package manager the build names what to install, and the guided deploys' CI templates install it only for sites that use the bridge.
- **Vite as a library, not a dev server.** The bridge can run Vite for one job, bundling a site's own JavaScript or TypeScript, and later React or Svelte islands; Vite plugins are usable only in that step. Skerry's own dev server stays in charge of pages, reloads and headers.
- **Never in the core.** Official integrations prefer native tools (math-core, tree-sitter) and use the bridge only as an optional alternative, so a site with no JavaScript integrations never needs Bun or Node. The build report lists every npm package and the integration that pulled it in.

## Developer tooling

Tooling ships as SwiftPM command plugins, and the dev server skips the Swift compiler for content and CSS changes, which keeps the common edits fast despite slow Swift builds.

| Command | Does |
| --- | --- |
| `swift package skerry new <name>` | Creates a project from the template: shared, server and client targets, a sample page, a content folder |
| `swift package skerry dev` | Builds, serves on localhost, watches files, reloads the browser over SSE |
| `swift package skerry build` | Writes `dist/` and the server binary; with islands, the Wasm module and loader |
| `swift package skerry preview` | Serves the production build locally |

| Change | Dev server response |
| --- | --- |
| Markdown or frontmatter in a collection | Re-read and re-validate content, re-render affected pages, reload; no Swift build |
| CSS file | Re-run scoping and `lightningcss`, swap the stylesheet; no Swift build, no full reload |
| Images, fonts, `public/` | Re-run the asset step, reload |
| Swift source (shared or server) | Incremental Swift build, restart the server, reload |
| Swift source (client) | Wasm build, reload; the slowest path, so islands should stay small |

Each command is subject to SwiftPM plugin permissions (network and file writes), which the template's README should explain.

### Dev toolbar

The development server adds a toolbar to every page, like Astro's dev toolbar. It is never part of a build, and it loads through a hashed script, so the CSP stays strict in development too.

| Panel | What it shows or does |
| --- | --- |
| Route | The current `Route` case, page type and rendering mode, `load` time, cache policy, headers and CSP: `skerry explain` for the open page |
| Audit | The page's accessibility results, budget use, live Core Web Vitals with the LCP element and layout shifts highlighted, speculation rules and back/forward-cache eligibility |
| Islands | Each island's props, size and mount time |
| Privacy | Cookies set, third parties loaded, and consent switches that simulate refusing, GPC or no choice |
| Experiments | Force a variant per layer and see which experiments apply |
| Search and sharing | Title, description, JSON-LD, a social card preview and the sitemap entry |
| Campaigns | Build a campaign link for the page |
| Simulate | No JS (the dev server serves the page without scripts), forced colors, reduced motion, dark mode and the browser floor's lowered CSS |
| Source | Open the page's Swift or Markdown file in Xcode or VS Code |

Integrations add panels through the integration API, declared like their other contributions, and the toolbar is keyboard accessible and passes the same accessibility checks as everything else.

### Error reporting

Errors reach a reporting service only through the site's own server, so no reporting SDK runs in the browser.

```swift
let site = Site(errors: .init(
    forward: .sentry(dsn: Env.sentryDSN),     // or any Sentry-protocol endpoint, such as GlitchTip
    collect: [.serverErrors, .clientErrors, .reports(.csp, .crash, .deprecation)],
    sampleRate: 1.0
))
```

- **First-party collection.** About 1 KB in the loader listens for `error` and `unhandledrejection` and posts a minimal event to `/_skerry/reports`, the endpoint CSP reports already use, so there is no third-party script, no new CSP origin and almost no budget cost. The browser's Reporting API already sends CSP violations and, where supported, crash, deprecation and intervention reports to `Reporting-Endpoints`, which covers pages without JS too.
- **Cleaned on the server, then forwarded.** The server strips query strings and fragments, drops the IP address, keeps only the message, stack, route, release and browser family, groups duplicates, rate-limits per visitor and overall, and forwards in Sentry's event format.
- **Server errors.** Swift has no official Sentry SDK, so server errors and traces go through the OpenTelemetry integration (`swift-otel`) or straight to Sentry's API; which ingestion route Sentry supports best is to be checked.
- **Island crashes.** The loader catches Wasm traps, and stacks are made readable from debug files uploaded at deploy (source maps for JS, debug info for Swift Wasm), uploaded to the service and never served publicly.
- **Releases.** Every report carries the release from the build provenance record, so an error points to the exact deploy.
- **Careful by default.** Errors only: browser performance tracing is off and session replay is never offered (Will not build). No breadcrumbs of input, form values or console. No identifiers by default; with analytics consent a report can carry the first-party session. Whether reports without identifiers need consent varies by jurisdiction, and the docs say so.
- **Untrusted input.** The endpoint caps size and rate and never echoes reports into pages.
- **Any Sentry-protocol service.** The adapter speaks Sentry's protocol, so self-hosted Sentry and GlitchTip work as well, and in development errors show in the dev toolbar instead of being forwarded.

### Component gallery

A dev-only `/_dev/components` route renders every component from static sample data, like SwiftUI previews without macros, and runs the accessibility checks on each one.

```swift
extension PostCard: ComponentPreviews {
    static var previews: [Preview<PostCard>] {
        [.init("Default", PostCard(post: .fixture)),
         .init("Long title", PostCard(post: .fixture(title: .longTitle))),
         .init("Right-to-left", PostCard(post: .fixture), locale: .arabic)]
    }
}
```

- Each preview renders in light, dark, forced colors, reduced motion and right-to-left, with axe and the contrast checks per preview, so issues surface at the component rather than the page.
- Previews double as snapshot tests in `SkerryTesting`.
- The route exists only in the dev server and is never built for production. It lands in phase 2.

## Testing for site authors

A `SkerryTesting` module lets authors test pages, routes and actions with Swift Testing, without a browser or a running server.

- **Rendered HTML.** `render(PostPage(post: .fixture), at: .post(slug: "hello"), in: site)` returns the HTML string for snapshot or substring checks.
- **Every route renders.** One call walks every prerendered route and every route a `Link` points at, and fails on a thrown error or a link to a route that does not render.
- **Actions.** Call a handler with typed input and assert on the typed failure, for example `#expect(throws: SubscribeFailure.invalidEmail)`.
- **Markup validity.** An optional CI step runs the Nu HTML Checker over `dist/`; the axe-core accessibility check from Decisions runs beside it.

```swift
import Testing
import SkerryTesting

@Test func postPageHasCanonicalLink() async throws {
    let html = try await render(PostPage(post: .fixture), at: .post(slug: "hello"), in: site)
    #expect(html.contains(#"<link rel="canonical" href="https://example.com/posts/hello/">"#))
}
```

This is a sketch and has not been compiled.

## Budgets

Each route has limits on what it ships, checked at build with the same error, warning and off severities as Accessibility, so "zero JavaScript by default" is a checked promise.

```swift
Site(budgets: .init(
    default: .init(html: .kb(60), css: .kb(30), js: .kb(0), wasm: .kb(0),
                   images: .kb(500), requests: 20, severity: .error),
    overrides: [
        .route(.playground, js: .kb(5), wasm: .kb(90),
               reason: "Interactive demo island"),
    ]
))
```

- **Measured as shipped.** Sizes are compressed bytes on the route's critical path: HTML, CSS, JS, Wasm and above-the-fold images; lazy images count toward a separate total. Each critical-path image counts as its largest variant in the best format, a worst case for a wide screen, so budgets never under-report.
- **Zero JS is the default budget.** A page that gains a script or island fails until its route declares a budget for it, with a reason, like the accessibility overrides. Framework enhancers count too: the consent banner's loader and the `.server` analytics beacon (Analytics) raise a route's JS budget by their size, and the build names each enhancer.
- **Third parties count.** `.direct` resources and ads count toward the routes that load them.
- **Reported per route.** The build prints each route's totals against its budget with the largest contributors, and CI can compare against the last build to flag growth.
- **Placeholder numbers.** The defaults above are starting points to tune against the sample site. Budgets land in phase 1.
- **Measurement.** The default, `Budgets(measurement: .estimate)`, measures each page inside its render task: Apple's Compression framework at brotli level 2 on macOS and zlib level 6 on Linux, overstating shipped size by about a fifth. `.exact` runs `brotli -q 11` through the command-line tool, as static hosts precompress. The report names the method, so numbers from different machines are not compared silently (Performance). With no images or scripts yet, phase 1 counts HTML, CSS and the favicon (as a request only); lazy images, third parties and comparison with the previous build come later. `Severity` is shared with the accessibility checks.

## Core Web Vitals

Sites pass Core Web Vitals unless they opt out of something. The targets are Google's, at the 75th percentile of real visits: LCP under 2.5 s, INP under 200 ms and CLS under 0.1. Most of this already holds by construction; the rest is checked at build and measured on real visits.

| Metric | Already handled |
| --- | --- |
| CLS | Images always carry `width` and `height`; fonts get metric-matched fallbacks, so the font swap moves no text; the consent banner is in the HTML, not injected; live updates replace content in place; skeletons keep the real layout |
| LCP | The hero image gets `fetchpriority="high"` and a preload; fonts are preloaded; no render-blocking JS; speculation rules prerender likely next pages; Early Hints are planned (Prefetching and prerendering) |
| INP | Zero JS by default; proof of work runs in a Web Worker; third-party embeds are facades until clicked |

**Build checks.**
- **Reserved space.** Embeds, iframes, video and ad slots must carry a size, which the types require, and islands declare theirs, so the page reserves space before they mount.
- **The likely LCP element per route.** The build picks the largest element a visitor sees first, usually the hero image or the first heading, and warns when it is a lazy image or a hero without `priority`; `skerry explain` shows the pick.
- **No late insertion above content.** Framework scripts and integrations may insert content only into space reserved for it, an integration rule (Integrations).
- **Long tasks.** Islands are measured in a browser with the Long Animation Frames API, as the phase 5 gate plans, and the loader yields during large mounts so input stays responsive.

**Measuring real visits.** The first-party analytics beacon also reports LCP, INP and CLS, about 1 KB more and no third-party script, as analytics data: without consent it is counted without a cookie or not at all. It records attribution too: the LCP element, the script behind a slow interaction (from Long Animation Frames) and the elements that shifted. The dev and admin pages show each route's 75th percentile next to experiment results, so a variant that wins conversions but worsens the vitals is visible. The fetch command can also read Google's field data from the Chrome UX Report API, with a key, into the build report.

**Budgets.** The Playwright job that runs the accessibility checks also loads key routes on a throttled phone profile and checks LCP, CLS and total blocking time against budgets with the usual error, warning and off severities (Budgets). When a route's field 75th percentile crosses a threshold, the report says so and names the likely cause.

## Performance

Measured on 2026-10-19 after the phase 1 fixes: once compiled, Skerry builds a Markdown blog about 4× faster than Astro 7.4 at its best setting, with about 1/30 of the memory, but a build from nothing is still 3× to 26× slower because Swift compiles its dependencies ([benchmarks/RESULTS-after-fixes.md](benchmarks/RESULTS-after-fixes.md); the first run, before the fixes, is [benchmarks/RESULTS.md](benchmarks/RESULTS.md)).

Both sites read the same Markdown files and wrote effectively identical HTML: every page has the same structure, and `sitemap.xml` and `robots.txt` match byte for byte. Medians of five runs (ten for the empty-output rows) on a MacBook Air (Apple M5, 24 GB), every run on AC power. Background load was 4 to 9, so treat small differences as noise.

| Measurement (5,000 posts unless noted) | Astro 7.4 | Skerry before fixes | Skerry after fixes |
| --- | ---: | ---: | ---: |
| Site build into an empty output directory | 3.3 s; 2.97 s with `build.concurrency: 32` | 56 s | 0.67 s (0.61 s budgets off) |
| Rebuild with unchanged content | 5.15 s | 53 s | 0.58 s site build, plus a 1.9 s no-op `swift build` |
| Compile from nothing | – | 57 s | 17.7 s |
| Cold build, total | 4.2 s | 116 s | 21.9 s |
| Cold build, total, 50 posts | 0.79 s | 113 s | 20.7 s |
| Cold build, total, 10,000 posts | 5.38 s tuned | – | 16.8 s (1.84 s of it site build) |
| Peak memory, site build | 2.1 to 3.9 GB | About 150 MB | 87 to 154 MB |

| Scenario | Expected before measuring | Measured |
| --- | --- | --- |
| Rendering 10k+ static pages, warm build | Swift likely faster | Confirmed. At 10,000 posts the site build is 2.9× faster than tuned Astro (1.84 s against 5.38 s) and an unchanged rebuild about 7× faster (0.93 s against 6.61 s). Skerry scaled a little worse than linearly from 5,000 to 10,000, so its lead narrows as sites grow |
| Small site, cold build | Astro likely faster or comparable | Confirmed: about 26× at 50 posts (120× before the fixes), all of it compiling |
| Build from nothing, large site | Not part of the original expectations | Astro wins, about 5× at 5,000 posts and 3× at 10,000. A straight-line extrapolation from those two points puts the crossover near 55,000 posts, which is not a measurement |
| Memory | Not part of the original expectations | About 25 to 30 times less, which suits small containers and CI runners |
| Dev edit-refresh | Astro clearly faster; no Vite HMR | Not measured end to end. A one-line edit rebuilds the binary in 1.9 s in debug and 5.8 s in release |
| Serverless cold start | Swift likely faster | Not measured |
| I/O- or image-heavy site | Roughly a wash | Not measured |

**What the fixes changed.** Each is in [`docs/README.md`](docs/README.md) ("Build performance") with tests:

1. **The crash** past about 4,090 pages: `brotli` now runs in batches of 500 files instead of one process with every page as an argument.
2. **The budget pass**, which was about 75% of a large build: the default `Budgets(measurement: .estimate)` now measures each page inside its render task (Apple's Compression framework at brotli level 2 on macOS, zlib level 6 on Linux). It costs about 0.06 s at 5,000 pages and overstates the shipped size by about a fifth, so a route near its limit is flagged early. `.exact` still runs `brotli -q 11`. Routes with `.off` budgets are skipped, and sizes are cached by ETag.
3. **A quadratic lookup** in the budget pass: routes are now looked up by path in a dictionary.
4. **Date formatting:** ISO and HTTP dates are formatted by hand, and the display formatter is cached per language.
5. **The pipeline:** pages render on every core and are written as they render. Unchanged files are skipped, stale ones removed, and `dist/` is no longer deleted.
6. **The cold compile:** the static builder no longer compiles Hummingbird, SwiftNIO or swift-crypto, because the server is behind the `Server` trait (Decisions). Without it the benchmark site resolves 2 remote packages instead of 26, and a no-op build drops from 1.8 s to 0.9 s.

**Astro had no setting that closed the gap.** Astro 7.4 already compiles `.astro` files with its Rust compiler by default, and it renders Markdown natively with Sätteri. `build.concurrency: 32` helped by about 10%. `experimental.parallelPrerender` made it slower and heavier (12.5 s and 11.6 GB at 10,000 posts). `experimental.incrementalBuild` did not skip unchanged pages.

**Where the remaining cold time goes.** A cold release compile takes 15 to 19 s:
- the Skerry framework, about 6 s;
- the build plugin's tool, about 4.4 s, which must finish before any site code compiles;
- Elementary and cmark-gfm, about 5 s;
- SwiftPM's own overhead, about 1.4 s per step.

The site's own code type-checks quickly, with its slowest function body at 7 ms. Debug builds halve the dev loop: 7.6 s cold and 1.9 s per edit, against 15 to 19 s and 5.8 s in release.

**The pitch.** Skerry's case is still type safety across server, islands and Swift apps, correct-by-construction output and a small memory footprint. Build speed is now a strength for content changes once the binary exists, which covers CI with a restored SwiftPM build cache. A build from nothing stays slower than Astro's for small and medium sites. Still to measure: the end-to-end dev loop, serverless cold starts, image-heavy sites and Linux.

## Differentiators

What only a Swift framework tied to Apple's platforms can offer, strongest first. The first three depend on a link between the app and the web that no JavaScript framework has.

### One route enum for the site and the app

`routes.manifest` already generates the web routes; it also generates the app's deep-link handling. A URL resolves to one typed `Route` on the website and in the app's navigation (`onOpenURL` into a `NavigationPath`), and universal links, Handoff and shared links all go through it. Renaming a route breaks the app's build, not a user's link. The generated parser lives in `AppDeclaration`, so the app imports no web code.

### Every action is an API and an agent tool

An action's typed input, failures and verification also generate an OpenAPI description, a JSON endpoint for the same handler, and an MCP tool for AI agents, all reusing the same validation, spam checks and rate limits. A site becomes usable by programs and agents without a second backend (People and programs), and actions accept JSON as well as forms.

### A privacy manifest for websites

Apps ship `PrivacyInfo.xcprivacy`; Skerry already knows every cookie, third party, processor and analytics flow, so it publishes the website equivalent: a machine-readable privacy manifest, the generated section of the privacy policy (Legal documents) and the consent banner, all from one source, checked against the app's own manifest.

### Checked guarantees and build provenance

Each build already proves no broken internal links, no WCAG A failures, a strict CSP with no inline script, met budgets and valid structured data. The site can publish that build report, and a signed provenance record (Sigstore and SLSA) shows which source commit produced which files, which matters most for security-minded sites such as the Example IdP.

### Content in the app, rendered natively

The Markdown collections that build the site (docs, help, legal documents, release notes) also ship in the app, rendered with the platform's own text system instead of a web view.

- **One content tree, two renderers.** The build parses content into a typed, platform-neutral tree (headings, paragraphs, lists, tables, code with its highlight tokens, math with its TeX source, images, callouts and typed links) and writes it as a versioned content bundle beside the HTML. The website renders the tree to HTML; the app renders the same tree natively. The tree's types live in a dependency-free product the app imports.
- **Native renderers.** SwiftUI views by default; TextKit 2 (`UITextView`, `NSTextView`) for long documents, where selection across paragraphs and performance matter; Core Text for special layout. Math renders natively from its TeX source with a Core Text typesetter such as SwiftMath. Code keeps the build's highlight tokens, mapped to the app's colors.
- **What native gains.** Dynamic Type, VoiceOver heading and link traits, dark mode, text selection and system fonts, with no web view's memory or loading cost.
- **Typed links navigate.** A link in content is a `Route`, so tapping it in the app opens the matching screen through the shared route enum, not a browser.
- **Custom nodes.** Each node type has a renderer protocol, so an app overrides how callouts or images look, as a theme does on the web. A directive with no native renderer shows a link to the web page, and the build lists which nodes fell back.
- **Updates without a release.** The bundle ships inside the app and can refresh from the site (`/_content/bundle`, signed, with an ETag), so help and legal text update between releases. It carries content, not code, which keeps within App Review's rule against downloading executable code.
- **The web view stays an option** for pages with web-only components.

### Xcode Cloud as a deploy path

App developers already use Xcode Cloud, so a post-build script can build and deploy the site with the app, and one release updates the App Store listing, what's new and the site together. What custom scripts allow for network access and secrets is to be checked.

### Small footprint as a hosting feature

About 90 MB at build against Astro's 2 to 4 GB, and a small single server binary, mean the cheapest container tiers and small CI runners work (Performance). The guided deploys say so in terms of cost, for example the smallest Cloud Run instance.

## Adoption

The design's weak spots for adoption are the first hour and the audience, not features.

1. **The first hour.** A 15 to 20 s compile before anything appears, against Astro's near-instant start (Performance).
   - In dev, Markdown, frontmatter and asset edits are re-rendered by the running binary without recompiling; only Swift edits rebuild, in debug, in about 2 s.
   - `swift package skerry new --template docs|blog|landing|app` starts a project with the first build cached, and CI templates restore the SwiftPM cache.
   - `swift package skerry deploy setup` and `deploy check` cover Cloudflare, Netlify, Vercel and GitHub Pages for static sites, and a Docker image on Cloud Run for the server (Guided deploys).
2. **Lead with Swift app developers.** They have a clear need and no current answer, and Skerry can offer what no JavaScript framework can: the app's site, support pages and legal documents in the app's package, from the app's models (For Swift app developers).
3. **The docs example becomes a product.** A Starlight-like docs theme that is also the real Skerry documentation, with API reference rendered from DocC, so any Swift package can get a docs site (Example projects).
4. **JavaScript libraries.** Using a chart or map library in a plain script needs no runtime: an import map with packages fetched from a CDN in the `.download` mode, version-locked and checked by SRI hash. Scripts that import npm packages are bundled through the opt-in JavaScript bridge (Integrations and extensibility).
5. **Editors and errors.** Xcode and the VS Code Swift extension should see generated route files before the first build; frontmatter and manifest errors give numbered fixes; dev shows an in-browser error overlay.
6. **Migrating from Astro.** Content collections carry over as Markdown with frontmatter. A guide and a command convert Astro content config into Swift schema structs; the optional `.astro` syntax (phase 6) is the long-term path.
7. **Windows.** Swift runs there, but the build plugin, lightningcss and libvips are untested; WSL is documented until they are.
8. **Trust.** An open license (Apache 2.0 or MIT), documentation on the Swift Package Index, semver with the API checks (Integrations and extensibility), DESIGN.md as the public roadmap, the published benchmark, and a pitch for Swift Server Workgroup incubation.

## Example projects

Two examples test opposite ends of the framework; `SampleSite` stays as the benchmark and test site.

### Docs site

A Starlight-like documentation site with no JavaScript beyond search, which becomes the real Skerry documentation so the docs and the example cannot drift apart.

| What it exercises | Skerry piece |
| --- | --- |
| Markdown pages with typed frontmatter, a sidebar from the route hierarchy, breadcrumbs, previous and next links | Content collections, routes and breadcrumbs from the route hierarchy |
| Search | A Pagefind integration, the first real one: its own route, a hashed script and files written after the build |
| Versions and moved pages | Route history and generated redirects |
| Translations | `hreflang` and String Catalogs |
| Code samples, icons, fonts, dark mode, social cards | Phase 2 assets, the SVG pass and zero-JS budgets |
| `TechArticle` and `BreadcrumbList` | The generated schema.org types |

**Documentation with DocC.** DocC is the documentation format for Swift packages, Skerry's own included: Swift developers already write `///` comments and `.docc` articles, double-backtick symbol links (` ``Site`` `) are resolved by the toolchain, and the same text feeds Xcode's Quick Help. Sites without a Swift package (marketing pages, blogs, help centers written by non-developers) keep plain Markdown, since DocC's directive set is narrower than a content site needs. The docs theme reads both: a `.docc` catalog is a first-class content source, and DocC-style directives (`@Metadata`, `@Row` and `@Column`, `@TabNavigator`, `> Note:` callouts) also work in plain Markdown collections, so authors learn one dialect.

**Rendering it.** DocC's web output is not hosted: Swift-DocC-Render is a JavaScript single-page app that renders in the browser, against the zero-JS promise, and would look unlike the rest of the site. DocC already writes each page as RenderNode JSON (under `data/documentation/`, with a published schema), so a content loader renders that instead.
- **Generate, then load.** The fetch or assets step runs `swift package generate-documentation` (or `docc convert`), and a `.docc(...)` loader reads the RenderNode JSON into typed content: symbol pages, articles, declarations with linked types, availability, topics and "See also".
- **Like any page.** The result is plain HTML with zero JS, the docs theme's navigation and breadcrumbs, Pagefind search, JSON-LD, sitemap entries, budgets and accessibility checks, and versions through route history.
- **Guides and reference together.** Guides can live in the catalog or in Markdown collections, and links between them and the reference are checked both ways.
- **Pinned.** The RenderNode format can change between Swift releases, so the loader pins a DocC version with contract tests, as for math-core and oxvg.
- **Fallbacks.** Interactive `@Tutorial` pages and rarer directives start as simpler renderings, and the build lists every page that fell back.
- **Not rebuilt.** Symbol resolution, links and inheritance stay DocC's job; there is no separate symbol-graph-to-HTML pipeline.
- **In apps too.** The same content tree feeds native app content (Differentiators), so a package's docs can ship inside an app.

**Managing a catalog.** The usual DocC pain points, and what Skerry adds:

| Pain point | What Skerry does |
| --- | --- |
| Code samples that silently drift from the API, as the landing page's README snippets did | Every sample is a DocC `@Snippet`, real Swift in a `Snippets/` folder that CI compiles, so a sample cannot drift; the README's own samples move to snippets too |
| Hand-curated topic groups, where new symbols land in an automatic "Other" group | A report lists symbols missing from every `## Topics` group and suggests group skeletons to paste in |
| Undocumented public API | DocC's documentation coverage becomes a budget-like check, a warning by default, with an optional minimum that fails the build |
| Broken `<doc:Article>` and symbol links found late | Checked on every build with "did you mean" suggestions, together with the site's typed links |
| Image naming rules such as `name@2x~dark.png` | One source image; the image pipeline makes the sizes and the dark variant as a `light-dark` `<picture>` |
| Starting pages | `swift package skerry docs new article <name>` and `docs new tutorial <name>` write correctly structured files |
| Previewing | `skerry dev` watches the catalog, re-runs DocC incrementally and shows it in the site's theme, unlike `preview-documentation`'s default look |
| Versions and deprecations | Each release's docs stay at their own URL through route history, and availability data marks "introduced in" and "deprecated in" automatically |

The documentation coverage option's exact name and status in current DocC, and how incremental `docc convert` can be, are to be checked.

It starts alongside phase 2.

### Example IdP

A greenfield identity provider, under a working name, based on an earlier concept of the user's: passkeys only, no passwords, no implicit flows and no unpartitioned third-party cookies. It shows the complex APIs, JavaScript interop and integrations, and it degrades in layers.

| Layer | Works in | What it shows |
| --- | --- | --- |
| OIDC by redirect: authorization code with PKCE and PAR, discovery, JWKS | Every browser | Forms and actions, sessions, CSRF, databases, per-route headers, the verification checks on sign-in |
| FedCM: the IdP's endpoints, `Sec-Fetch-Dest: webidentity` checks and the `Set-Login` header | Chrome and Edge | Routes with special requirements, and enhancing a working page |
| Passkeys through `swift-server/webauthn-swift` | Every current browser, with JS | Swift-to-JS interop: an island or plain script calling `navigator.credentials` with shared ceremony types |
| A small relying-party demo | Any browser | FedCM with the redirect as fallback |
| The iOS app | Swift app | `ASWebAuthenticationSession` with the shared types |
| The IdP as an integration | — | Its `.well-known` routes, scripts and origins declared in an envelope, added to a site in one line |

It also uses SSE for device-code sign-in status, route caching on the JWKS endpoint and per-route CSP hashes for the passkey script. The README states plainly that it is a demonstration without a security audit.

**Adjustments to the original concept.**
- **Swift instead of TypeScript and npm**, keeping its conventions: descriptive names, maintained libraries for cryptography (`jwt-kit` for JOSE, `webauthn-swift` for passkeys), and "impossible" stated plainly instead of a fragile workaround.
- **DPoP** for access tokens, and **mTLS** terminated at the proxy and forwarded in headers that middleware trusts only from a configured proxy and strips from everyone else.
- **CHIPS** for the embedded widget, plus the Storage Access API (`requestStorageAccess`), since partitioned cookies otherwise mean a separate sign-in on each partner's site.
- **Private State Tokens issued by the IdP** after a passkey sign-in and redeemed by partners, which shows the spam checks from the issuer's side.
- **DBSC, described correctly.** The browser proves possession of its key only when a short-lived cookie is refreshed (the server sends `Secure-Session-Registration`; at the refresh endpoint it answers with `Secure-Session-Challenge`, and the browser replies with a signed JWT in `Secure-Session-Response` and sends `Sec-Secure-Session-Id`), not on every request. Chrome 145 began a gradual rollout on Windows with TPM-backed keys and Chrome 146 made it generally available there (April 2026); reports say it has reached macOS, which is to be rechecked ([Chrome](https://developer.chrome.com/docs/web-platform/device-bound-session-credentials)).
- **Signed HTTP Exchanges dropped.** The format forbids `Set-Cookie` and other stateful headers, and a response that varies by cookie is shown only to visitors without cookies, so they cannot carry authenticated UI. The ecosystem is also winding down: Google Trust Services stopped issuing SXG certificates around 2026-09-30 ([Google](https://developers.google.com/public-key-infrastructure/updates/july2026-sxg-deprecation)). The widget script ships with an SRI hash and `Cross-Origin-Resource-Policy`, and signed-in UI stays inside the partitioned iframe.
- **Embedding.** The widget route takes a per-partner `frame-ancestors` allowlist, partners must grant `publickey-credentials-get` to the iframe, and Safari's limits on passkeys in cross-origin iframes need testing. Signing in prefers FedCM or a popup with `COOP: same-origin-allow-popups`, since an iframe hides the address bar.
- **FedCM structured tokens.** Since Chrome 143, the ID assertion endpoint can return a structured JSON object as `token`, so the IdP returns typed claims instead of an opaque string ([Chrome](https://developer.chrome.com/blog/fedcm-chrome-143-updates)).

**Open decisions.**
1. **No Swift `oidc-provider`.** The plan is a deliberately narrow provider (authorization code, PKCE, PAR and DPoP only) on `jwt-kit`, tested in CI with the OpenID Foundation conformance suite. A Node sidecar would break the no-Node rule.
2. **Passkeys only means no sign-in without JS**, against principle 1. The proposal is a named override, "sign-in requires JavaScript", rather than an emailed one-time link.
3. **Postgres instead of MongoDB**, to stay on the Databases default.

**Strengthening it.**
1. **Account recovery**, the real target once passwords are gone: at least two passkeys or one plus recovery codes, a recovery waiting period with a cancel link sent to every device, never email alone, and the WebAuthn Signals API so password managers drop revoked passkeys.
2. **FAPI 2.0.** The choices already match it; add the `iss` authorization response parameter (RFC 9207), short-lived access tokens, and sender-constrained refresh tokens that do not rotate, since FAPI 2.0 prohibits refresh token rotation outside extraordinary circumstances; sign with ES256 or EdDSA, a subset of what it allows (PS256 too) ([FAPI 2.0](https://openid.net/specs/fapi-security-profile-2_0-final.html)).
3. **Revocation across partners.** Shared Signals with CAEP and RISC, OIDC Back-Channel Logout, and `Clear-Site-Data` on sign-out.
4. **Privacy between partners.** Pairwise subject identifiers, minimal claims, consent records, export and deletion, and Rich Authorization Requests (RFC 9396) for precise consent screens.
5. **AI agents as clients.** Protected Resource Metadata (RFC 9728) and resource indicators (RFC 8707) with Bearer tokens, which the MCP authorization spec requires, and no token passthrough, which it forbids ([MCP](https://modelcontextprotocol.io/specification/2025-11-25/basic/authorization)). Beyond MCP, token exchange (RFC 8693) issues narrower delegated tokens, bound with DPoP for agents that support it.
6. **Partner trust.** OpenID Federation as an alternative to manual registration, with mTLS kept for transport.
7. **Step-up.** `acr`, `amr` and `max_age` for fresh checks before risky actions, passkey Related Origin Requests across the IdP's own domains, and an optional authenticator allowlist for enterprise partners.
8. **Operations.** Signing keys in a KMS or HSM with overlapping JWKS rotation, a hash-chained append-only audit log, a threat model, parser fuzzing, the OpenID and FAPI conformance suites in CI, an external audit before real use, and multi-region availability.
9. **Optional:** the Digital Credentials API for checking a government ID from a phone wallet, once its support is confirmed.

**Adoption.**
1. **Two partner levels:** standard (code with PKCE and `private_key_jwt`) and high assurance (FAPI 2.0 with PAR, DPoP and mTLS), with the same user sign-in; tests against Auth.js, Spring Security and ASP.NET; and a sandbox with test users, `localhost` redirects and no certificate.
2. **The cold start:** lead with agent delegation, pairwise identifiers and cross-partner revocation; allow account creation through Apple, Google or GitHub before adding a passkey; and work as an external provider inside Entra ID, Okta and Auth0.
3. **Device coverage:** hardware security keys, cross-device sign-in by QR code, and documented paths for shared computers, locked-down work browsers and old Android.
4. **Browser coverage:** FedCM, DBSC and Private State Tokens are Chrome-only, so the redirect path must be equally polished, with a published support table.
5. **Enterprise:** SCIM early, organizations, roles, exportable audit logs, and SAML as an optional bridge outside the core.
6. **Trust:** OpenID Certification and FAPI results, an external audit, a bug bounty, a status page and incident reports, open source and self-hostable.
7. **Moving in and out:** easy account linking for people arriving from other providers, and a documented exit with data export and a partner migration path.

It starts after phase 3, and FedCM working with the redirect fallback joins the phase 5 gate.

## Risks and open questions

The largest risks are Wasm bundle size, the immaturity of the client-side Swift ecosystem, and the scope of Astro's built-ins.

| Risk or question | Why it matters | How to resolve |
| --- | --- | --- |
| Wasm bundle size under real props and `Codable` | Could erase the zero-JS advantage; measured: Embedded islands are 20 to 80 KB brotli, standard Swift is about 1 MB | Retired for Embedded Swift; the remaining risks are the Embedded subset and the slow cold builds |
| Can ElementaryUI mount into server-rendered DOM? | Resolved: no hydration; it mounts fresh and appends | Use custom-element islands with a removed placeholder; true hydration needs upstream work |
| WebAPIKit stability and coverage | Last commit Jan 2026; no Embedded Swift support | Resolved: skip it; use JavaScriptKit 0.59.0, adding BridgeJS imports once stable |
| Image pipeline on Linux | ImageIO and Core Image are Apple-only | Decided: a thin libvips binding in the `skerry-images` package; libvips is a system dependency (Homebrew on macOS, apt on Linux) only for sites that use images |
| Accessibility correctness of extracted `Form`, `Dialog` | A wrong abstraction is worse than none | axe-core checks via Playwright against WCAG 2.2 AA in CI; always keep a raw escape hatch |
| compiler-rs parser is JS/TS-only | Parser lives in the oxc fork and parses frontmatter and expressions as JS/TS; codegen targets Astro's JS runtime | Do not fork; write a standalone template parser and reuse css_scoping.rs and the syntax spec |
| Swift compile times | Slow edit-refresh loop; island cold builds took 4 to 6 minutes (swift-syntax macros); a static site's cold build took 116 s before the 2026-10-19 fixes and 21.9 s after, against Astro's 4.2 s; most of the rest is compiling the framework, not the server stack, which is now behind the `Server` trait | Split the static builder from the server (Decisions), restore the SwiftPM build cache in CI, small generated units, plugin-driven incremental builds, a full-reload dev server |
| Cookie consent implications of the `js` hint | Jurisdiction-dependent | Make it optional; the consent registry classifies it (see Privacy and consent) |
| Scope of built-ins | Astro's accreted over years | Strict build order; ship Page, Image and forms first |
| Cross-site request forgery on actions | Every action is a plain form post, so without a check another site can submit it with the visitor's cookies | Build it into Form in phase 3a: a token per form, an Origin check on every action, SameSite=Lax cookies by default; exempt only bearer-authenticated app calls, never a claimed client type (CSRF for shared web and app actions) |
| Splitting Swift Wasm output | Indirect calls through witness tables may force most code into `core`, leaving little gain | Resolved by the spike: 67.5% stayed in core and data never splits, so tiered bundles are the plan (Island modules) |
| Proof-of-work replay and scale | Replay protection needs shared storage across server instances, and determined senders out-compute phones | Signed, expiring, single-use challenges bound to the CSRF token; rate limits and adaptive difficulty do the heavy lifting (Spam and abuse) |
| Unverified agent and crawler conventions | `llms.txt`, Content Signals, Web Bot Auth and WebMCP may change or fade | Opt-in or watch list only; nothing in the core depends on them (People and programs) |
| Third-party proxy and downloaded files | A loose proxy is a server-side request forgery hole; downloaded files can go stale or carry advisories | Exact allowlists, no cross-host redirects, stripped headers; a lockfile with hashes, an update command and age and advisory warnings (Third-party resources) |
| Linux support | Image, font and compression code could drift between platforms | The core avoids CryptoKit and ImageIO (pure-Swift SHA-256), and Linux CI runs on GitHub; budget estimates still use Compression on macOS and zlib on Linux |

### Decisions from phase 1 (2026-10-16)

The eight questions phase 1 raised were decided on 2026-10-16 and are implemented in the phase 1 package, each with tests.

1. **Route enums.** A `routes.manifest` file generates the route enum, so each URL shape is written once; a Swift-value table was rejected because it needs reflection, which Embedded Swift lacks (Phase 1 example).
2. **Typealias file.** The build plugin generates each site's `Link` and `PageMeta` typealiases when the route type is named `Route`.
3. **Fragments.** Each page type declares an `Anchors` enum; site-wide `Fragment` symbols stay for anchors shared across pages (Typed fragments and link checking).
4. **Prerendered versus on-demand `load`.** `Page` splits into `PrerenderedPage` and `OnDemandPage`, so reading the request in a prerendered page is a compile error (Data loading and errors).
5. **Escape hatch.** The build fails on `import Elementary` in site targets, except allowlisted files with a reason (HTML element tiers).
6. **Server delivery.** Production serves the prebuilt `dist/` for prerendered routes; the dev server renders per request (Deployment targets).
7. **Budget compression.** Budgets measure brotli, with zlib on Linux (Budgets).
8. **Redirect codes.** 308 for permanent and 307 for temporary redirects everywhere, route history included (Route history).

## Milestones and build order

Build the server-rendered core first and the Wasm islands last, with each phase gated on one demonstrable result.

```mermaid
flowchart TB
  p1["<b>1. Page core</b><br/>Page, PageMeta, Site, typed routes, JSON-LD"] --> g1{{"Gate: sample site builds as static HTML; JSON-LD passes validation"}}
  g1 --> p2["<b>2. Assets</b><br/>Image and Font, asset symbols, libvips on Linux"] --> g2{{"Gate: hero and lazy images ship AVIF, WebP and JPEG srcset with dimensions; a local font preloads with a computed fallback; identical HTML on macOS and Linux; 5,000-post benchmark with images"}}
  g2 --> p3["<b>3a. Forms and actions</b><br/>Action, FormError, PRG flow, Session and flash cookie, CSRF, always-on checks, the enhancer"] --> g3{{"Gate: subscribe form works with JS off and through the enhancer from one handler; cross-site and tokenless posts refused; macOS and Linux, dev and Hummingbird"}}
  g3 --> p3b["<b>3b. Actions as APIs and server data</b><br/>JSON actions and bearer tokens, SkerryDatabase, route caching, OpenAPI"] --> g3b{{"Gate: a JSON call and a form post reach one handler with the same checks; a bearer call skips CSRF and a cookie call does not; an on-demand page reads a database and is invalidated by tag"}}
  g3b --> p4["<b>4. Content and live updates</b><br/>Collections with Codable schemas, SSE fragments"] --> g4{{"Gate: bad frontmatter fails the build; live update reuses page components"}}
  g4 --> p5["<b>5. Islands</b><br/>Loader, wasm32 build, one client:visible island"] --> g5{{"Gate: bundle size and mount time vs plain JS and Preact, in a browser"}}
  g5 --> p6["<b>6. .astro syntax (optional)</b><br/>Standalone template parser, Swift emitter"] --> g6{{"Gate: parser maps frontmatter spans so errors point at .astro lines"}}
```

The gates are proposed acceptance checks, not commitments. Extension points ship with the phase that needs them, the integration hooks exist from phase 2 as `@_spi(Integration)` for first-party packages, and the public `Integration` protocol follows phase 5 (Integrations and extensibility). The docs site starts alongside phase 2 and the Example IdP after phase 3 (Example projects). The first benchmark (a 5,000-page site against Astro) ran at the end of phase 1 on 2026-10-16 and again after the fixes on 2026-10-19, so performance claims rest on measurement (Performance).

**Status and next steps (2026-10-23).** For anyone continuing from here, such as a cloud session:
- **Merged on `main`:** phase 1, the server package split (Skerry-swift/skerry#1), the friction fixes with layout primitives and `extraSchema` (#3), and phase 2 assets with `SkerryAssets` and the `skerry-images` package (#2). Getting started (#4) adds `skerry new` with four templates and `dev`/`build`/`preview` with `_headers` and `_redirects`. The landing-page experiment and its `FRICTION.md` are in `landing-page/`.
- **Next:** the Skerry rename across code, CI, docs and this file, after the GitHub org and a domain are registered and a direct trademark search is done; a clean phase 2 compile timing on AC power on a healthy machine (the Mac froze repeatedly during the last runs); phase 3a (split accepted 2026-10-23: Decisions, "Phase 3 scope" and the three rows after it), with where actions run when a site deploys to a static host still to decide before its build check; the i18n design; the docs site with the DocC loader; the Video section, still undrafted.
- **Working rules:** implementation sessions record deviations in the package README and do not edit this file; benchmarks run only on AC power; the user approves merges.

**Phase 1 status (2026-10-21).** Phase 1's gate is met: the sample site builds to `dist/`, and its JSON-LD passes an offline schema.org check against a hand-written subset of types. The suite passes on Swift 6.4 and in the swift:6.4 Linux image, and Linux CI runs on GitHub ([Skerry-swift/skerry](https://github.com/Skerry-swift/skerry)): 3 min 15 s cold and 33 s with the cache. Route history, typed fragments, budgets, conditional requests, the eight decisions from phase 1 and the leftovers all work. The leftovers are `Env`, `500.html`, typed query parameters with defaults, minimal locale prefixes, per-page cache policy, the meta-CSP fallback, header assertions and content-model checks. The six benchmark fixes are in, and the re-run is in Performance. Built since 2026-10-19: `Site(redirects:)`, breadcrumbs from the route hierarchy, and each route's rendering mode taken from its page type alone. Still open:
- `hreflang`, String Catalogs and full i18n routing;
- layout primitives;
- typed cookies;
- an online JSON-LD validator run.

`SkerryServer` is now behind the `Server` trait (2026-12-23; its own package from 2026-10-21), so a static site resolves only the core's dependencies. Phase 2 (Assets) is decided (2026-10-21; see Decisions): libvips through a thin binding, encoding in the site's build step, WOFF2 metrics read directly, downloads only in the fetch command, and the gate in the Decisions row "Phase 2 gate" and the diagram above.
