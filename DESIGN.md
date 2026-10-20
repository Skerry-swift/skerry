# swift-astro Design Doc

Updated 2026-10-16 · proxy-alt

## Summary and goals

swift-astro is a full-stack Swift web framework that keeps Astro's philosophy (HTML-first output, zero JavaScript by default, built-in APIs for the hard parts of the web) while letting the Swift compiler check the whole stack.

- Authors declare intent (a page, an image, a font, a form) and the framework emits correct, accessible, fast HTML.
- Every page works with JavaScript disabled; scripts and WebAssembly only enhance.
- Server and client share one set of types: props, routes, actions and errors.
- Output is static-friendly and cacheable by default, with SSR only where data requires it.

## Non-goals

swift-astro is not trying to be an Astro clone, a SwiftUI port, or a general single-page-app framework.

- **No Astro ecosystem compatibility.** React, Vue, Svelte, MDX and Vite plugins need Node and are out of scope; a Node or Bun subprocess is the escape hatch if ever needed.
- **No SwiftUI semantics on the web.** SwiftUI's layout model does not map to HTML and CSS, so the API is HTML-first.
- **No client-heavy app framework.** Highly interactive apps belong in a JS framework or in an opt-in island.
- **No promise of faster builds or a faster dev loop.** Astro builds faster cold and warm, and Swift compile times will trail Vite HMR (see Performance).
- **No hand-maintained vocabularies.** HTML elements and schema.org types are generated or limited to the subset that matters.

## Why not existing Swift tools

Existing Swift site tools are either static-only generators or a server with untyped templates; none combines static output, server rendering, typed actions and islands in one package.

| Tool | What it is | What swift-astro adds |
| --- | --- | --- |
| Publish | Static site generator using the Plot HTML DSL | Server rendering, actions, islands, built-in image and font handling |
| Ignite | Static site builder with SwiftUI-style components | HTML-first API with no SwiftUI semantics, server rendering, actions |
| Saga | Code-first static site generator with pluggable readers and renderers | Typed routes, server rendering, actions, islands |
| Toucan | Static site generator using Markdown and Mustache templates | Type-checked templates, server rendering, actions |
| Vapor with Leaf | Server framework with string-based templates | Templates the compiler checks, static output by default, islands |
| Elementary with Hummingbird | Typed HTML rendering and a light server: building blocks, not a framework | swift-astro builds on both and adds routing, built-in APIs, the build plugin and islands |

This comparison is from memory and was not re-checked against each project's current release.

## Design principles

Seven rules decide every API question in this document.

1. **HTML is the output contract.** Every API compiles to ordinary, accessible markup that works with JavaScript disabled.
2. **Zero JavaScript by default.** Scripts or WebAssembly ship only for explicit islands and enhancers.
3. **The baseline is always correct.** Enhancement is additive: it may trim redundancy or add convenience, never supply functionality the baseline lacks.
4. **Extract the concern.** Authors state intent (`Image`, `Font`, `Form`, `PageMeta`) and the framework decides tags, attributes, assets and ordering.
5. **Make illegal states unrepresentable.** Sum types, required parameters and exhaustive `switch` replace optional-prop sprawl and stringly-typed values.
6. **Keep escape hatches.** A raw HTML element and direct `JSObject` access exist for what the abstractions do not cover.
7. **Built for people and programs.** Reading is open and cheap for every client, writing is accountable whoever sends it, and the owner's policy for crawlers and agents is published in machine-readable form (People and programs).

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

The stack is Elementary for HTML and Hummingbird 2 for the server, with prerendering by default; each choice below names the phase that first needs it. Rows were accepted on 2026-10-15 and 2026-10-16.

| Area | Decision | Why | Phase | Status |
| --- | --- | --- | --- | --- |
| HTML library | Build on Elementary, with a hand-designed typed layer for the 30-40 Tier 1 elements | Same author as ElementaryUI; result builders, no macros, streaming output | 1 | Accepted |
| Web server | Hummingbird 2 | Light, async/await, pairs with Elementary, can run serverless later | 1 | Accepted |
| Static vs on-demand | Each route declares `.prerender` or `.onDemand` in the route enum, default `.prerender`; action endpoints are always on-demand | Keeps "static by default" checkable by the compiler | 1 | Accepted |
| Escaping | All output is escaped by default; raw markup only through `RawHTML(unsafe:)` | One rule instead of per-feature escaping | 1 | Accepted |
| Codegen | Result builders plus build-plugin codegen; no macros in the server core | swift-syntax made island cold builds take 4 to 6 minutes | 1 | Accepted |
| Platforms | macOS and Linux, Swift 6.4.1 | The measurements used 6.4.1; servers run on Linux | 1 | Accepted |
| Deployment | Static `dist/` plus a Hummingbird binary in a container; serverless only if the phase 1 benchmark shows cold starts matter | Simplest path that covers both outputs | 1 | Accepted |
| Images | libvips on macOS and Linux, not ImageIO | Same output everywhere, one code path to test | 2 | Accepted |
| CSS | Port `css_scoping.rs` (about 2.2k lines) to Swift; the `lightningcss` binary does processing | No Rust build step in the framework | 2 | Accepted |
| Sessions | `Session` on signed, short-lived cookies | The form flash cookie needs signing anyway | 3 | Accepted |
| Content | swift-markdown for Markdown, Yams for frontmatter, decoded into `Codable` schema structs | Bad frontmatter fails the build with a precise error | 4 | Accepted |
| Island UI | Thin JavaScriptKit islands by default; ElementaryUI opt-in, paid once per site | About 20 KB vs 70 to 80 KB brotli | 5 | Accepted |
| Island props | The build plugin generates hand-written decoders from the shared struct | `Codable` is unavailable under Embedded Swift | 5 | Accepted |
| JS interop | JavaScriptKit pinned to exactly 0.59.0 until ElementaryUI accepts 0.60; BridgeJS stays experimental; no WebAPIKit | Every ElementaryUI release requires 0.59.x (Island modules) | 5 | Accepted |
| Island delivery | Tiered bundles: a thin JavaScriptKit tier and an ElementaryUI tier, plus island-set bundles when they save enough | The 2026-10-16 spike: they match or beat post-link splitting with no new tooling | 5 | Accepted |
| `.astro` syntax | Stays last and optional: a standalone parser, no fork of compiler-rs or oxc | See Authoring model | 6 | Accepted |
| Accessibility checks | axe-core via Playwright against WCAG 2.2 AA, run on the sample site in CI | Catches regressions in extracted components such as Form and Dialog | All | Accepted |
| Analytics | Server-side by default: a first-party beacon plus events from action handlers, forwarded to GA4 or other adapters; client tags such as gtag are opt-in | Accurate conversions, no third-party JS, strict CSP kept | 3 | Accepted |
| Ads | Server-side ad selection by default (house, contextual, Prebid Server); client ad scripts opt-in per route and contained on a separate origin | Ad scripts are the largest privacy, security and performance risk on a page | Later | Accepted |
| Write-path protection | Honeypot, timing and rate limits always; adaptive proof of work when JS is available; vendor CAPTCHAs only as opt-in presets | Forms keep working without JS, first-party and private | 3 | Accepted |
| Budgets | Per-route budgets using the accessibility severity system, zero JS by default | Turns zero JS by default into a checked promise | 1 | Accepted |
| Route history | Renamed and removed routes recorded in a typed history that generates redirects | URLs are a public contract | 1 | Accepted |
| Route table | A `routes.manifest` file generates the route enum and the per-site typealiases | Each URL shape written once, without swift-syntax or reflection | 1 | Accepted |
| Page protocols | `PrerenderedPage` and `OnDemandPage`; only on-demand `load` receives a request | Reading the request while prerendering becomes a compile error | 1 | Accepted |
| Fragments | Per-page `Anchors` enums, plus site-wide `Fragment` symbols for shared anchors | Per-page checking without scanning source | 1 | Accepted |
| Tier 3 enforcement | Build error on `import Elementary` in site targets, with a reasoned allowlist | Keeps the curated element set from being bypassed | 1 | Accepted |
| Production delivery | The server serves prebuilt `dist/` for prerendered routes; dev renders per request | The server and static hosts serve the same bytes | 1 | Accepted |
| Budget measurement | Brotli, with zlib on Linux | Budgets measure what hosts ship | 1 | Accepted |
| Redirect codes | 308 permanent and 307 temporary everywhere | 301 can turn a POST into a GET | 1 | Accepted |
| Package targets | The static builder is split from the server: a static site depends only on the core and static-build targets, and the Hummingbird server is a separate target and product | The server stack was most of a static site's 57 s cold compile in the 2026-10-16 benchmark | 1 | Accepted |
| schema.org types | A generated module for all of schema.org (v30.1) using per-property protocols over dictionary storage, under the hand-designed `PageKind` | Whole vocabulary in 10.6 s debug and 21 s release; stored-property shapes took 3 to 4 minutes | 2 | Accepted |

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

A page is a Swift type: the generated route enum supplies its URL and rendering mode, `PageMeta` its head, and the content builder its markup. This is the API the phase 1 package in `swift-astro/` implements ([README](swift-astro/README.md)).

Routes are declared once in a manifest, and the build plugin generates the `Route` enum, its `location`, `init?(location:)` and `rendering`, plus the site's `Link` and `PageMeta` typealiases:

```text
# routes.manifest
enum Route

# case    shape                   options
home      /
about     /about
post      /posts/:slug
search    /search?q=:query        on-demand
```

```swift
import SwiftAstro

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

| Concern | swift-astro API | Emits (no JS) |
| --- | --- | --- |
| Head and SEO | `PageMeta`, `Site` | `<title>`, meta, Open Graph, canonical, one JSON-LD `@graph` |
| Images | `Image(.hero, alt:)` with assets as generated symbols | `<img>`/`<picture>` with `srcset`, intrinsic dimensions, lazy loading, AVIF/WebP; `sizes="auto"` on lazy images so authors need no `sizes` value ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/img)), and `fetchpriority="high"` on the hero image ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Attributes/fetchpriority)) |
| Fonts | `Font(.inter, weights:)` | `@font-face`, preload, metric-adjusted fallbacks, CSS variables |
| Content | `Collection<Post>` with a `Codable` schema | Typed queries; invalid frontmatter fails the build |
| Forms and actions | `Action<Input, Failure>` | Real `<form method="post">` handled server-side; needs an on-demand route |
| Routing and i18n | `Route` enums | Real URLs, `hreflang`, typed links |
| Navigation | `Link(to:)` | `<a href>`, prefetch via `<link rel="prefetch">` or speculation rules; prefetch is a bonus, links work without it |
| Transitions | `Page(transition:)` | CSS cross-document view transitions |
| Security headers | `Site(security:)`, phase 1 | CSP, HSTS, CORS, cross-origin isolation and related headers generated per route (see Security headers) |
| Environment | `Env` struct, phase 1 | Nothing; typed config checked at startup, missing values fail fast |
| Sessions | `Session`, phase 3 | Signed, short-lived cookies; also backs the form flash cookie |
| Live collections | Later | Covered for now by Live updates (SSE fragments) |
| Server islands | Not planned | Streaming HTML and SSE fragments cover most uses |

**From the Astro docs check.** Astro has no built-in SEO or head component, so `PageMeta` and JSON-LD are a differentiator, not a port. Astro's Fonts API is stable since 6.0, and its view-transitions component is `<ClientRouter />` since 5.0. Middleware became stable in 2.6, prefetching moved into core in 3.5, i18n routing became stable in 4.0, and sessions became stable in 5.7 ([FACT-CHECK.md](FACT-CHECK.md)).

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
            .file("Fonts/Brand-Regular.woff2", weight: 400),
            .file("Fonts/Brand-Bold.woff2", weight: 700),
        ]),
        name: "Brand", fallbacks: [.serif]
    )
}

let site = Site(fonts: [.inter, .brand])

struct PostPage: Page {
    static let fonts: [FontUse] = [.inter.preload(weights: [400]), .brand]
}
```

| Astro | swift-astro | Why |
| --- | --- | --- |
| `cssVariable: "--font-roboto"` | `FontFamily.inter`; `--font-inter` generated from it | A typo is a compile error, and Swift-side styles use the same symbol |
| `<Font />` placed in `<head>` by hand | Pages declare `fonts`; `Page` writes the `@font-face` rules and preloads | Cannot be forgotten, and preloads are per page |
| `weights: ["300 700"]` strings | `.variable(100...900)`, `.static(400, 700)` | Checked when compiling |
| `fallbacks: ["sans-serif"]` | `[.systemUI, .sansSerif]` | Generic families cannot be misspelled |
| `optimizedFallbacks` | On by default: `size-adjust` and ascent/descent overrides computed at build | Swift reads the metrics from the font file's tables, so no CoreText and it works on Linux |
| `formats` | WOFF2 only by default | Every browser at any realistic floor supports it |
| `fontData` | `FontFamily.inter.files` | Social card rendering gets file paths directly |
| Downloads cached in `.astro/fonts` (dev) and `node_modules/.astro/fonts` (builds), copied to `_astro/fonts` | The third-party `.download` mode | Lockfile entry with hash, license and fetch date; listed in the privacy report |

Providers cover a subset of Astro's, which are Adobe, Bunny, Fontshare, Fontsource, Google, Google Icons, NPM and local files. Google, Bunny, Fontshare, Fontsource and local files default to `.download`, since their fonts are mostly under the OFL. Adobe's terms forbid self-hosting its web fonts (they must load through Adobe's embed code), so the Adobe preset is `.direct` ([FACT-CHECK.md](FACT-CHECK.md)). The `@font-face` rules go into the generated stylesheet, so the CSP needs no `style-src` exception. Local font files can live in the shared module's resources, so an iOS app and the site use the same files. Subsetting to the characters a site uses, with HarfBuzz's subsetter, can come later.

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

Beyond the built-ins, swift-astro reuses the Apple tooling Swift developers already know and turns common web chores into typed declarations; each API below works without JavaScript. All were accepted on 2026-10-15.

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
| 3 | Typed form fields | `Form(for: SignupInput.self)` | Labels, input types and constraint attributes from the action's input type, validated again on the server |
| 3 | CSRF and origin checks | Nothing; built into `Form` | A token per form and an `Origin` check on every action |
| 3 | File uploads | `FileField` on the input type, with a size limit | Multipart parsing, limits, streaming to disk |
| 3 | Small enhancers | `CopyButton`, `ShareButton`, `Time(_, style: .relative)`, `ConfirmSubmit`, `Dialog(trigger:)` | A working baseline, upgraded by roughly 1 KB of JS where JS adds anything |
| 3 | Email | An `Email` built from the same components | Inlined CSS and only elements mail clients render reliably |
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

    var message: LocalizedStringResource {   // exhaustive: every error has text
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

Every write path gets the same layered checks whether a person or a script sends it: free checks that need no JS, adaptive proof of work when JS is available, and an optional vendor CAPTCHA for high-value targets.

```swift
Action<SubscribeInput, SubscribeFailure>(
    protection: .proofOfWork(.adaptive, noJS: .acceptWithChecks)
)
```

1. **Always on, no JS.** A honeypot field, a minimum fill time and per-action rate limits.
2. **Proof of work, when JS is available.** The server issues a stateless challenge (random salt, expiry, difficulty and action name, signed with an HMAC); prerendered pages fetch it from `/_pow/challenge?action=…`, since cached HTML cannot carry one. A same-origin Web Worker solves it from the form's first focus, usually before the person finishes typing, using a small Wasm SHA-256 rather than one WebCrypto call per guess. The solution travels in a hidden field with the ordinary form post, and the server checks signature, expiry, action, hash and single use before the handler runs.
3. **Vendor CAPTCHA, optional.** Turnstile or hCaptcha as `.direct` third-party presets.

| `noJS` setting | Behavior | When |
| --- | --- | --- |
| `.acceptWithChecks` (default) | Accepted after the always-on checks | Most forms |
| `.moderate` | Accepted and held for review | Comments and other user-generated content |
| `.reject` | Refused | Only through an explicit, reasoned override, since it breaks the no-JS principle |

- **Adaptive difficulty.** Normal traffic gets a fraction of a second of work even on an old phone; many submissions from one IP range, honeypot hits, failed attempts or odd timing raise it.
- **A cost, not a wall.** Senders with servers or GPUs compute far faster than cheap phones, so proof of work deters cheap mass spam while rate limits and adaptive difficulty handle determined attackers. Battery cost is another reason normal difficulty stays tiny.
- **Actions only.** Content pages are never behind proof of work, which would lock out no-JS visitors, crawlers and agents (People and programs). Programs with API keys skip it and are limited per key.
- **Replay.** Used solutions sit in a replay cache until they expire; with several server instances it needs shared storage, and binding solutions to the CSRF token narrows the window.
- **Accessibility and privacy.** No puzzle; if someone has to wait, a polite live region says "Verifying…". No cookies, nothing stored on the device and no third party, so it is essential security processing and needs no consent.
- **Prior art.** ALTCHA is an MIT-licensed proof-of-work CAPTCHA with a versioned protocol and server libraries in many languages. The challenge format targets its protocol version 2 (HMAC-signed challenges, PBKDF2/SHA-256 by default), so sites can reuse its widget and libraries; swift-astro uses proof of work only, without ALTCHA's image or audio code-challenge fallback ([FACT-CHECK.md](FACT-CHECK.md)).

## Live updates

Live data is the one feature that genuinely needs JavaScript, so it is a thin enhancement over a page that is already complete.

- **Baseline.** The page is correct on load; optional polling is `<meta http-equiv="refresh">` inside `<noscript>`.
- **Enhancement.** A roughly 1 KB enhancer opens an `EventSource` and swaps streamed HTML fragments into elements by id. Authors declare it as `Live(.comments(post.id))`.
- **One template.** The server renders streamed fragments with the same Swift components as the initial page, so there is no second client-side template to keep in sync.
- **Initial streaming.** Chunked, suspense-style HTML streaming for slow sections works without JS on first load.

HTML has no declarative SSE, so there is no JS-free equivalent of the enhancement; the baseline simply stays valid without it.

**Safe insertion.** The enhancer inserts each fragment with `setHTML()` from the HTML Sanitizer API ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/Element/setHTML)), which always strips `script`, `iframe`, `embed`, `object`, SVG `use` and event-handler attributes. A fragment that carries unescaped user content still cannot run script, and because `setHTML()` always sanitizes, it needs no Trusted Types policy. Browsers below the floor fall back to `innerHTML` under the framework's Trusted Types policy (Security headers).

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

CSS stays real CSS: a typed Swift CSS DSL adds the least value of any layer here, so styles are authored as CSS and processed by native tools.

- **Authoring.** Plain CSS next to components, with scoping done by the framework (a generated attribute and rewritten selectors, as Astro does).
- **Processing.** Shell out to the lightningcss binary for nesting, prefixes and minification.
- **Typed tokens (optional).** coenttb/swift-css-types, BinaryBirds/swift-css or PointFreeHTML are candidates for design tokens or styles generated from Swift data; their APIs and maintenance are unverified.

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
| Wasm features | Islands | `wasm-opt` feature flags follow the floor; a required feature the floor lacks fails the build |
| Modern JavaScript | Author scripts | Lowered by esbuild with targets from the floor, added only when a site has author scripts |
| `setHTML()` | Live updates | Falls back to innerHTML under the framework's Trusted Types policy |
| Customizable select | `Select` | The native select, with its parts unstyled |
| `closedby` | `Dialog` | Esc and the close button still work; click-outside dismissal is lost |
| `Integrity-Policy`, `No-Vary-Search` | Headers | Ignored by browsers that do not know them; nothing breaks |
| Compression dictionaries | Wasm and CSS assets | Ordinary Brotli or gzip |

Framework-owned JavaScript (the loader, enhancers) is written to Baseline widely available and needs no build step. Author CSS gets lowering but no feature check, since lightningcss's CLI cannot report unsupported features; a Baseline lint can run in CI. `swift package astro browsers` prints the floor as browser versions and lists every feature in use with its status. Tests in Playwright cover only current browser engines, so floor versions need a device cloud or manual checks.

lightningcss's targets and lowering, its lack of a CLI feature report, and the Baseline definitions were confirmed against the lightningcss docs and the web-features project on 2026-10-16 ([FACT-CHECK.md](FACT-CHECK.md)). lightningcss lowers `color-mix()` and relative colors only when no variables are involved, and its custom-media support is a draft feature behind `--custom-media`.

## HTML element tiers

Elements that affect accessibility, SEO or performance get first-class APIs with required parameters; structural and rare elements get a generic wrapper; obsolete ones are not exposed.

| Tier | Elements | Treatment |
| --- | --- | --- |
| 1. First-class | `html`/`head`/`body`/`title`/`meta`/`link` (owned by `Page`); `header`, `nav`, `main`, `footer`, `aside`, `section`, `article`; `h1`-`h6` (level derived from nesting); `p`, lists, `blockquote`, `figure`, `pre`/`code`; `a`, `em`, `strong`, `time`, `abbr`; `img`, `picture`, `video`, `audio`; form controls and `label`; `table` family with `scope`; `details`, `dialog`; `script`, `noscript`, `template` | Typed API, required attributes, content-model checks |
| 2. Generic wrapper | `div`, `span`, `dl`, `address`, `cite`, `q`, `svg`, `math`, `canvas`, `iframe` (with `sandbox`, `title` defaults), `slot`, custom elements | `Element("tag")` with typed attributes, generated from spec data |
| 3. Not exposed | `font`, `center`, `big`, `marquee`, `frame`; presentational `b`/`i`/`u`; layout tables; `onclick` divs standing in for buttons | Offer `Button`, `Link`, `Strong`, `Emphasis` instead |

The type system should encode the content rules HTML has but never enforces: `li` only inside `ul`/`ol`, no `a` inside `a`, void elements have no children, `img` requires `alt`, `input` requires an associated label, and `a` requires an `href` (otherwise it should be a `button`).

The plan is roughly 30-40 hand-designed Tier 1 elements, with the long tail generated from the HTML spec.

**Keeping Tier 3 out.** Site code imports `SwiftAstro`, which re-exports only a curated set of Elementary elements, so `HTMLRaw` and Tier 3 tags such as `b`, `i`, `u` and `s` are not in scope. A file that imports `Elementary` directly can still reach them, so the build plugin fails the build at any `import Elementary` (including scoped imports such as `import struct Elementary.HTMLRaw`) unless the file is listed in the target's `EscapeHatches.txt` with a reason; an entry without a reason is an error, and a stale entry a warning. Sites that enable `MemberImportVisibility` need an explicit `import Elementary` for modifiers such as `.attributes(…)`.

**Escaping details.** Attribute values escape `&` and `"`, which is safe inside quoted attributes per the HTML spec; `<` is left as is there. The JSON-LD block also escapes `<`, `>`, `&`, U+2028 and U+2029.

**Select and dialog.** `Select` emits a customizable select: a `<button>` holding `<selectedcontent>` inside `<select>` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/selectedcontent)), so every part can be styled with no JS once the CSS opts in, and browsers without support show the native select. `Dialog` sets `closedby` ([MDN](https://developer.mozilla.org/en-US/docs/Web/API/HTMLDialogElement/closedBy)): `any` for light dismiss, `closerequest` for Esc and other platform close actions only, or `none` when only a button may close it, so dismissal is declared in markup instead of scripted.

## Accessibility

Most accessibility failures are missing names, wrong ARIA and colors that break in high-contrast modes, so the framework makes them inexpressible or build failures: native semantics first, ARIA generated from typed relationships, and color tokens that already know the extreme display modes.

### Generated ARIA

| By hand today | swift-astro |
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
- **Static checks without a browser.** `SwiftAstroTesting` checks heading order, landmarks, names on every control and duplicate ids.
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
- **Webhooks.** An on-demand route receives CMS webhooks, verifies their signature, and triggers an incremental build or, on hosts with revalidation, purges the affected pages (Deployment targets).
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
| RSS and Atom feeds | `Feed` built from a `Collection` | `feed.xml` | Same file, served | 4 |
| Favicons and app icons | One SVG or the app's `.xcassets` AppIcon (Icons) | SVG favicon, ICO, apple-touch-icon, manifest icons | Same files, served | 2 |
| `/.well-known/gpc.json` | Privacy and consent settings | `gpc.json` | Same file, served | 3 |
| `ads.txt` and `app-ads.txt` | Authorized sellers in `Site(ads:)` | `ads.txt`, `app-ads.txt` | Same files, served | With ads |

The feed lands in phase 4 because it needs content collections; everything else lands with the page core.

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

  `.blockAICrawlers()` blocks the training list by default; `.blockAICrawlers(.training, .search)` adds AI search. Tokens come from each vendor's documentation ([FACT-CHECK.md](FACT-CHECK.md)).
- **Safe staging.** Outside production (from `Env`), every response gets an `X-Robots-Tag: noindex` header and robots.txt allows crawling, with no setup. Disallowing crawling would hide the `noindex` from Google, which can then still index linked staging URLs, the same reason the conflict check below exists ([FACT-CHECK.md](FACT-CHECK.md)). Putting staging behind authentication is recommended as well.
- **Conflict check.** A page marked `noindex` that robots also disallows is a build error: crawlers cannot fetch it, so they never see the `noindex`.
- **Sitemap link.** The `Sitemap:` line is added with an absolute URL.

**Sitemap entries**

| Entry | Comes from | Emits | Phase |
| --- | --- | --- | --- |
| Page URL | Every indexable prerendered route; on-demand routes opt in with `sitemapEntries()` | `loc`, plus `lastmod` from the content's date or file change; `priority` and `changefreq` are left out because Google ignores them | 1 |
| Language versions | Locales on the route enum | `xhtml:link` alternates per locale | 1 |
| Images | Every `Image` on an indexable page | `image:image` with `image:loc`, up to 1,000 per page | 2 |
| Videos | `Video(src:, title:, description:, thumbnail:, duration:)`, all but duration required | `video:video` with thumbnail, title, description, content or player URL, duration, publication date; the same data adds a `VideoObject` to the page's JSON-LD | 2 |
| News | A `Collection` marked as news | `news:news` for articles from the last two days | 4 |

Past 50,000 URLs or 50 MB uncompressed, output splits into a sitemap index. The Google rules here (ignored tags, image tag deprecations, limits) were confirmed against Google Search Central on 2026-10-16 ([FACT-CHECK.md](FACT-CHECK.md)). Video descriptions are capped at 2,048 characters and durations at 1 to 28,800 seconds, and a news sitemap holds at most 1,000 `news:news` entries.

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

## Security headers

The framework knows every script, style, island, image origin, embed and form on a page, so it generates strict headers per route instead of asking authors to write them; authors only declare exceptions, and a resource the policy would block is a build error, not a console error in production.

```swift
let site = Site(
    security: .strict
        .allowImages(from: "https://cdn.example.com")
        .cors(for: .action(\.subscribe), .origins(["https://app.example.com"], credentials: true))
        .hsts(.preload)  // opt-in: preload is hard to undo
)

struct PlaygroundPage: Page {
    static let security = PageSecurity.crossOriginIsolated  // COOP + COEP, for threaded Wasm
}
```

| Header | Default | Changes when |
| --- | --- | --- |
| `Content-Security-Policy` | `default-src 'self'`; scripts by hash; `object-src 'none'`; `base-uri 'none'`; `form-action 'self'`; `frame-ancestors 'none'`; `upgrade-insecure-requests` | A page has an island (adds `'wasm-unsafe-eval'`), a remote image or embed (adds that origin), or a declared third-party script (adds it, with Subresource Integrity required) |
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

**Integrity by default.** `Integrity-Policy` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Integrity-Policy)) makes the browser block any script or stylesheet loaded without integrity metadata, and block `no-cors` requests for those types. The framework writes every `<script>` and stylesheet `<link>`, so it adds `integrity` hashes and `crossorigin` to all of them and sends `Integrity-Policy: blocked-destinations=(script), endpoints=(default)`. A third-party script then needs an integrity hash and a host that answers with CORS, or it will not load. Chrome 138, Firefox 145 and Safari 26 enforce it for scripts; no browser enforces it for stylesheets by default (Firefox has it behind a preference), so stylesheets still get integrity hashes but `style` joins the policy only once the floor's browsers enforce it ([FACT-CHECK.md](FACT-CHECK.md)).

**Report-only rollout.** `.reportOnly` applies to every policy, not just CSP: the framework sends the report-only form of each header, `Content-Security-Policy-Report-Only`, `Cross-Origin-Embedder-Policy-Report-Only` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Cross-Origin-Embedder-Policy-Report-Only)), `Integrity-Policy-Report-Only` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Integrity-Policy-Report-Only)) and `Permissions-Policy-Report-Only` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Permissions-Policy-Report-Only), experimental). `Reporting-Endpoints` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Reporting-Endpoints)) declares the framework's `default` endpoint, and each policy names it itself: CSP through `report-to default`, `Integrity-Policy` through `endpoints=(default)`, and COEP through a `report-to="default"` parameter. Permissions-Policy has no field for it, so its reports fall back to `default`, in Chromium only, where Permissions-Policy is supported. CSP also sends `report-uri` for browsers without `report-to`, which Firefox gained only in 149, and Firefox's `Integrity-Policy-Report-Only` logs to the console and ignores `endpoints` ([FACT-CHECK.md](FACT-CHECK.md)).

**CORS.** Bad combinations cannot be written: `.any` takes no credentials, and `.origins([...], credentials:)` lists exact URLs. Preflight `OPTIONS` requests and `Vary: Origin` are handled automatically. The iOS app's JSON calls need no CORS, since only browsers on another origin enforce it.

**Cross-origin isolation.** `PageSecurity.crossOriginIsolated` sets COOP `same-origin` and COEP `require-corp` ([MDN](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Cross-Origin-Embedder-Policy)), which unlock `SharedArrayBuffer` for threaded Wasm islands in every current browser. `.credentialless` is an opt-in: it loads cross-origin images without cookies instead of requiring every image host to send CORP, but Safari does not support it, so there the page is not isolated ([FACT-CHECK.md](FACT-CHECK.md)). The loader checks `crossOriginIsolated` and falls back to single-threaded islands when it is false. The build then checks that every cross-origin script and frame on that page can load under COEP, and names the ones that cannot.

**Client hints.** Hints such as `Sec-CH-Prefers-Reduced-Motion` and `Save-Data` are typed as optionals, so code must handle a browser that sends none; most browsers outside Chromium send few or none. Each hint read adds a `Vary` entry, so hints are allowed only on on-demand routes, never prerendered ones, and they may trim bytes but never remove features, as in Progressive enhancement.

**Fetch metadata.** Actions reject cross-site requests that are not navigations, using `Sec-Fetch-Site` and `Sec-Fetch-Mode` ([MDN guide](https://developer.mozilla.org/en-US/docs/Web/HTTP/Guides/Fetch_metadata)); this backs up the CSRF token rather than replacing it.

**Static hosts.** Headers ship in the host's header file where one exists (for example `_headers`). Otherwise CSP falls back to a `<meta>` tag, which cannot carry `frame-ancestors` or reporting, and the build lists the headers it could not apply. In phase 1, which ships no scripts, the CSP is `script-src 'none'`, and `Integrity-Policy` with `endpoints=(default)` and `Reporting-Endpoints` are sent only by the server, which serves the report endpoint at `/_astro/reports`; static hosts get neither.

**Checks.** `SwiftAstroTesting` can assert a route's headers, and the build prints a per-route header report. The header values were checked against MDN and the OWASP HTTP Headers Cheat Sheet on 2026-10-16 ([FACT-CHECK.md](FACT-CHECK.md)): the defaults match OWASP's recommendations, with `Cross-Origin-Resource-Policy: same-origin` stricter than OWASP's `same-site` example (use `same-site` when assets are shared across subdomains), and `Permissions-Policy` honored by Chromium only.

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
- **Downloads go stale.** `swift package astro vendor update` refreshes them and shows the diff; the build warns past a set age or on a known advisory.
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
| Prerendered pages stay cacheable | The banner is always in the HTML and hidden under `@media (scripting: none)`, which is correct because JS trackers cannot run without JS; with JS, the loader shows it only if no choice is stored; no `Vary: Cookie` |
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
- **Declaring support.** The build writes `/.well-known/gpc.json`, served as `application/json`, with `{"gpc": true, "lastUpdate": "<date>"}` as the GPC specification defines; `Sec-GPC` is exactly `1` ([FACT-CHECK.md](FACT-CHECK.md)).
- **US opt-out link.** A `DoNotSellLink()` for California-style laws, wired to the same consent state.

Showing the banner everywhere is the default; showing it only in the EU and UK needs a country header from the host, so it works only on on-demand or edge routes. The framework provides mechanisms, not legal advice, and the docs should say so. Together with the third-party report, the build's privacy report (cookies, third parties, signals honored, whether consent is required) is raw material for a privacy policy.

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

**Identity and consent.** With analytics consent, a first-party `Cookie<ClientID>(purpose: .analytics)` keeps GA4 users and sessions intact. Without it there is no cookie: the event is dropped, or counted cookieless with a daily-rotating salted hash, as Plausible does; whether that needs consent depends on jurisdiction, so the docs say to check with counsel. For client modes, the framework's consent state drives Google Consent Mode v2 (denied by default, updated on choice); for `.server`, the Measurement Protocol payload has only two consent fields, `ad_user_data` and `ad_personalization`, with no analytics field, so analytics consent is enforced by not sending or by the cookieless path, and GPC or a refusal of ads sets both fields to `DENIED` ([FACT-CHECK.md](FACT-CHECK.md)).

**GA4 caveats.** These follow Google's current Measurement Protocol docs ([FACT-CHECK.md](FACT-CHECK.md)).

- **Server-only GA4 is partial.** Google says the Measurement Protocol is meant to augment its tag, which must also be used, and that sending only through it may give partial reporting. The `.server` default stays, because the same pipeline feeds Plausible, PostHog and a site's own database, but the GA4 adapter warns that reports will be partial and points to `.client(.proxied)` for full GA4.
- **Fields.** Required: `api_secret` and `measurement_id` (query parameters) and `client_id`. Recommended: `session_id` and `engagement_time_msec`, without which events may not count toward engaged sessions or realtime; `session_id` must arrive within 24 hours of the session start. The Measurement Protocol does not derive traffic sources by itself.
- **Location and device.** GA4 never uses the request's IP or user agent implicitly; without tagging it has no location or device data unless the endpoint sends `user_location.country_id` (from the host's country header) or a truncated `ip_override`, and `user_agent` or a `device` object.
- **Limits.** 25 events per request, 25 parameters per event, a 130 kB body, and events backdated up to 72 hours.

The dev server sends to the Measurement Protocol's validation endpoint and logs events locally, and `SwiftAstroTesting` can assert that an action emitted an event.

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

## Deployment targets

The build writes one host-neutral deployment manifest, and an adapter turns it into the files each host expects; a fully static site deploys anywhere, and only on-demand routes need a host that can run Swift.

```swift
let site = Site(adapter: .vercel)  // or: swift package astro build --target netlify
```

The manifest lists every route with its rendering mode, the headers and cache policy per route (Caching, Security headers), redirects and rewrites, and the asset files. Each adapter maps what its host supports and the build prints what it could not map, as it already does for headers on static hosts.

| Target | Headers and redirects | On-demand routes | Phase |
| --- | --- | --- | --- |
| Any static host (GitHub Pages, S3) | None: CSP falls back to `<meta>`, redirects become meta-refresh pages | Not supported; the build fails if any route is `.onDemand` | 1 |
| Container (Fly.io, Cloud Run, Render, Railway) | Served by the Hummingbird binary | The same binary; the adapter writes a Dockerfile with a fully static Linux binary (static Linux SDK) on a minimal base image | 1 |
| Netlify | `_headers` and `_redirects` | No Swift functions: a rewrite in `_redirects` proxies on-demand paths to a container or Lambda | 1 for static, 2 for proxying |
| Cloudflare Pages | `_headers` and `_redirects` (same format as Netlify) | Proxied to a container or Lambda, as on Netlify | 1 for static, 2 for proxying |
| Vercel | Build Output API: `.vercel/output/config.json` routes and headers | A Swift function through the Build Output API's custom runtime, following community precedent (swift-vercel); needs verifying | 1 for static, later for functions |
| AWS Lambda with S3 and CloudFront | CloudFront response headers and redirect rules | Hummingbird Lambda on the Swift AWS Lambda runtime | Later |

**Hybrid by default.** Prerendered pages always go to the host's CDN as static files, and only `.onDemand` routes, actions and SSE reach Swift, through a function or a proxy rule. SSE needs a long-lived connection, so on function hosts with short time limits the build warns that live updates need the container or proxy route.

**Cache headers by kind.** Prerendered and on-demand routes differ in cache headers (`public, max-age=0, must-revalidate` with an `ETag`, against `private, no-cache`). In production, `SiteServer(site:prebuilt:)` serves prerendered routes, hashed assets, `robots.txt`, the sitemap and `404.html` from the built `dist/`, with ETags and `Last-Modified` from the build's page index, and renders only on-demand routes, so the server and static hosts serve the same bytes; it refuses to start without a build. The development server still renders every route per request.

**Images stay build-time.** The `Image` pipeline already produces every size at build, so adapters do not use host image services (Vercel Image Optimization, Netlify Image CDN); an opt-in can come later for remote images.

**Later: cache revalidation.** A page policy such as `.cache(.revalidate(after: .hours(1)))` could map to Vercel's incremental static regeneration or Netlify's durable cache, and to plain `s-maxage` with `stale-while-revalidate` elsewhere.

Host file formats and runtime support here are from memory and change often; each adapter should be checked against the host's current docs before it ships.

## Middleware and auth

Middleware runs after the URL resolves to a `Route`, so rules are written against route cases, and what it learns reaches loaders and actions as typed context values.

Order for an on-demand request:

1. Hummingbird middleware: logging and compression.
2. Route resolution: the URL becomes a `Route` case, or a 404.
3. swift-astro middleware: sees the `Route` and can set typed values such as `context.user`, redirect, or throw `PageError.unauthorized`.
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
- **Tests.** `SwiftAstroTesting` asserts on every action that a cookie-authenticated POST without a token is rejected and a bearer-authenticated call without one is accepted.

## Developer tooling

Tooling ships as SwiftPM command plugins, and the dev server skips the Swift compiler for content and CSS changes, which keeps the common edits fast despite slow Swift builds.

| Command | Does |
| --- | --- |
| `swift package astro new <name>` | Creates a project from the template: shared, server and client targets, a sample page, a content folder |
| `swift package astro dev` | Builds, serves on localhost, watches files, reloads the browser over SSE |
| `swift package astro build` | Writes `dist/` and the server binary; with islands, the Wasm module and loader |
| `swift package astro preview` | Serves the production build locally |

| Change | Dev server response |
| --- | --- |
| Markdown or frontmatter in a collection | Re-read and re-validate content, re-render affected pages, reload; no Swift build |
| CSS file | Re-run scoping and `lightningcss`, swap the stylesheet; no Swift build, no full reload |
| Images, fonts, `public/` | Re-run the asset step, reload |
| Swift source (shared or server) | Incremental Swift build, restart the server, reload |
| Swift source (client) | Wasm build, reload; the slowest path, so islands should stay small |

Each command is subject to SwiftPM plugin permissions (network and file writes), which the template's README should explain.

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
- Previews double as snapshot tests in `SwiftAstroTesting`.
- The route exists only in the dev server and is never built for production. It lands in phase 2.

## Testing for site authors

A `SwiftAstroTesting` module lets authors test pages, routes and actions with Swift Testing, without a browser or a running server.

- **Rendered HTML.** `render(PostPage(post: .fixture), at: .post(slug: "hello"), in: site)` returns the HTML string for snapshot or substring checks.
- **Every route renders.** One call walks every prerendered route and every route a `Link` points at, and fails on a thrown error or a link to a route that does not render.
- **Actions.** Call a handler with typed input and assert on the typed failure, for example `#expect(throws: SubscribeFailure.invalidEmail)`.
- **Markup validity.** An optional CI step runs the Nu HTML Checker over `dist/`; the axe-core accessibility check from Decisions runs beside it.

```swift
import Testing
import SwiftAstroTesting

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

- **Measured as shipped.** Sizes are compressed bytes on the route's critical path: HTML, CSS, JS, Wasm and above-the-fold images; lazy images count toward a separate total.
- **Zero JS is the default budget.** A page that gains a script or island fails until its route declares a budget for it, with a reason, like the accessibility overrides. Framework enhancers count too, so a site with a consent banner raises its JS budget by that enhancer's size, and the build names the enhancer.
- **Third parties count.** `.direct` resources and ads count toward the routes that load them.
- **Reported per route.** The build prints each route's totals against its budget with the largest contributors, and CI can compare against the last build to flag growth.
- **Placeholder numbers.** The defaults above are starting points to tune against the sample site. Budgets land in phase 1.
- **Measurement.** Budgets measure brotli at `-q 11` through the `brotli` command-line tool, as static hosts precompress; without it they fall back to Apple's Compression brotli (level 2, slightly overstating sizes) and then to zlib, and the report names the method so numbers from different machines are not compared silently. With no images or scripts yet, phase 1 counts HTML, CSS and the favicon (as a request only); lazy images, third parties and comparison with the previous build come later. `Severity` is shared with the accessibility checks.

## Performance

Measured on 2026-10-16, Astro 7.4 builds a 5,000-page Markdown blog faster than swift-astro, while swift-astro uses 15 to 24 times less memory, so build speed is not the pitch ([benchmarks/RESULTS.md](benchmarks/RESULTS.md)).

Both sites read the same 5,000 Markdown files and wrote effectively identical HTML (`sitemap.xml` and `robots.txt` matched byte for byte). Medians of five runs on a MacBook Air (Apple M5, 24 GB, on AC power); background load makes them accurate to about 30%.

| Measurement | Astro 7.4 | swift-astro as built | swift-astro with two fixes |
| --- | ---: | ---: | ---: |
| Warm build | 5.8 s | Crashes past about 4,090 pages; 56 s with the crash patched | 10.7 s: 5.0 s site build plus a 2 to 4 s no-op `swift build` |
| Cold build | 3.7 s | 116 s: 57 s compiling dependencies, 56 s building the site | Compile time unchanged |
| Cold build, 50 pages | 0.9 s | About 113 s, nearly all compiling | Compile time unchanged |
| Peak memory, site build | 2.1 to 2.7 GB | About 150 MB | About 140 MB |

The two fixes were batching the `brotli` calls and replacing a linear search with a dictionary in the budget pass.

| Scenario | Expected before measuring | Measured |
| --- | --- | --- |
| Rendering 10k+ static pages, warm build | Swift likely faster | Not confirmed at 5,000 pages. Rendering the pages takes about 1.4 s, but the build pipeline around it loses, and even fixed, the site-build step only ties Astro, which now renders Markdown natively in Rust (its Sätteri processor), not JavaScript |
| Small site, cold build | Astro likely faster or comparable | Confirmed and understated: Astro is about 120 times faster at 50 pages and 30 times at 5,000, because swift-astro compiles its whole dependency graph |
| Memory | Not part of the original expectations | swift-astro uses 15 to 24 times less, which suits small containers and CI runners |
| Dev edit-refresh | Astro clearly faster; no Vite HMR | Not measured |
| Serverless cold start | Swift likely faster | Not measured |
| I/O- or image-heavy site | Roughly a wash | Not measured |

**Being fixed now.** The phase 1 package is fixing what the benchmark found, then re-running it into `benchmarks/RESULTS-after-fixes.md`:

1. **The crash.** Every page went to one `brotli` process as arguments, past Foundation's 4,096-argument limit.
2. **The budget pass**, about 75% of a large build: it ran `brotli -q 11` on every page even with budgets off. It will skip `.off` routes, cache sizes by content hash and run in parallel.
3. **A quadratic lookup** in the budget pass, about 12.5 million path computations at 5,000 pages.
4. **Date formatters** created on every call, the largest cost inside rendering.
5. **The pipeline shape:** single-threaded rendering, all output held in memory, and every file deleted and atomically rewritten.
6. **The cold compile:** a static-only site compiled Hummingbird, SwiftNIO and swift-crypto, most of the 57 s, so the static builder is being split from the server (Decisions).

**The pitch.** swift-astro's case is type safety across server, islands and Swift apps, correct-by-construction output, and a small memory footprint, not raw build speed. Cold builds will stay slower than Astro's, because Swift compiles dependencies from source; the target split shrinks that for static sites, and CI should restore the SwiftPM build cache. A 10,000-page run, the dev loop, serverless cold starts and Linux are still to be measured.

## Risks and open questions

The largest risks are Wasm bundle size, the immaturity of the client-side Swift ecosystem, and the scope of Astro's built-ins.

| Risk or question | Why it matters | How to resolve |
| --- | --- | --- |
| Wasm bundle size under real props and `Codable` | Could erase the zero-JS advantage; measured: Embedded islands are 20 to 80 KB brotli, standard Swift is about 1 MB | Retired for Embedded Swift; the remaining risks are the Embedded subset and the slow cold builds |
| Can ElementaryUI mount into server-rendered DOM? | Resolved: no hydration; it mounts fresh and appends | Use custom-element islands with a removed placeholder; true hydration needs upstream work |
| WebAPIKit stability and coverage | Last commit Jan 2026; no Embedded Swift support | Resolved: skip it; use JavaScriptKit 0.59.0, adding BridgeJS imports once stable |
| Image pipeline on Linux | ImageIO is Apple-only | Wrap libvips; accept a system dependency |
| Accessibility correctness of extracted `Form`, `Dialog` | A wrong abstraction is worse than none | axe-core checks via Playwright against WCAG 2.2 AA in CI; always keep a raw escape hatch |
| compiler-rs parser is JS/TS-only | Parser lives in the oxc fork and parses frontmatter and expressions as JS/TS; codegen targets Astro's JS runtime | Do not fork; write a standalone template parser and reuse css_scoping.rs and the syntax spec |
| Swift compile times | Slow edit-refresh loop; island cold builds took 4 to 6 minutes (swift-syntax macros); a static site's cold build took 116 s against Astro's 3.7 s, 57 s of it compiling the server stack | Split the static builder from the server (Decisions), restore the SwiftPM build cache in CI, small generated units, plugin-driven incremental builds, a full-reload dev server |
| Cookie consent implications of the `js` hint | Jurisdiction-dependent | Make it optional; the consent registry classifies it (see Privacy and consent) |
| Scope of built-ins | Astro's accreted over years | Strict build order; ship Page, Image and forms first |
| Cross-site request forgery on actions | Every action is a plain form post, so without a check another site can submit it with the visitor's cookies | Build it into Form in phase 3: a token per form, an Origin check on every action, SameSite=Lax cookies by default; exempt only bearer-authenticated app calls, never a claimed client type (CSRF for shared web and app actions) |
| Splitting Swift Wasm output | Indirect calls through witness tables may force most code into `core`, leaving little gain | Resolved by the spike: 67.5% stayed in core and data never splits, so tiered bundles are the plan (Island modules) |
| Proof-of-work replay and scale | Replay protection needs shared storage across server instances, and determined senders out-compute phones | Signed, expiring, single-use challenges bound to the CSRF token; rate limits and adaptive difficulty do the heavy lifting (Spam and abuse) |
| Unverified agent and crawler conventions | `llms.txt`, Content Signals, Web Bot Auth and WebMCP may change or fade | Opt-in or watch list only; nothing in the core depends on them (People and programs) |
| Third-party proxy and downloaded files | A loose proxy is a server-side request forgery hole; downloaded files can go stale or carry advisories | Exact allowlists, no cross-host redirects, stripped headers; a lockfile with hashes, an update command and age and advisory warnings (Third-party resources) |
| Linux support | The phase 1 build has only run on macOS | It avoids CryptoKit and ImageIO (pure-Swift SHA-256); add a Linux CI job before phase 2 |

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
  g1 --> p2["<b>2. Assets</b><br/>Image and Font, asset symbols, libvips on Linux"] --> g2{{"Gate: images ship srcset and dimensions; fonts preload with fallbacks"}}
  g2 --> p3["<b>3. Forms and actions</b><br/>Action, FormError, PRG flow, flash cookie"] --> g3{{"Gate: subscribe form works with JS off; same handler serves the enhancer"}}
  g3 --> p4["<b>4. Content and live updates</b><br/>Collections with Codable schemas, SSE fragments"] --> g4{{"Gate: bad frontmatter fails the build; live update reuses page components"}}
  g4 --> p5["<b>5. Islands</b><br/>Loader, wasm32 build, one client:visible island"] --> g5{{"Gate: bundle size and mount time vs plain JS and Preact, in a browser"}}
  g5 --> p6["<b>6. .astro syntax (optional)</b><br/>Standalone template parser, Swift emitter"] --> g6{{"Gate: parser maps frontmatter spans so errors point at .astro lines"}}
```

The gates are proposed acceptance checks, not commitments. The first benchmark (a 5,000-page site against Astro) ran at the end of phase 1 on 2026-10-16, so performance claims rest on measurement (Performance).

**Phase 1 status (2026-10-16).** The page core is built in `swift-astro/`: 97 tests pass on Swift 6.4 and 6.4.1, the sample site builds to `dist/`, and its JSON-LD passes an offline schema.org check against a hand-written subset of types; no online validator has been run yet. Route history, typed fragments, budgets, conditional requests and the eight decisions from phase 1 work. The benchmark found that Astro builds faster and that the build crashed past about 4,090 pages; the six fixes are in progress (Performance). Still open from phase 1: manifest syntax for locale prefixes and query parameters with defaults, deriving each route's rendering mode from one place instead of both the manifest and the page protocol, `Site(redirects:)`, `500.html`, breadcrumbs from the route hierarchy, `hreflang` and String Catalogs, layout primitives, typed query parameters and cookies, per-page cache policy, the `Env` struct, header assertions in `SwiftAstroTesting`, the meta-CSP fallback, content-model checks such as `li` only inside lists, the 5,000-page benchmark, a Linux build, and checking header values, AI-crawler tokens and sitemap limits against current sources.
