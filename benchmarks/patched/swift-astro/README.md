# swift-astro: phase 1 (page core)

This package is phase 1 of the framework described in [`../DESIGN.md`](../DESIGN.md). It covers pages, typed routes, head and SEO metadata, and one JSON-LD `@graph` per page. It also has a static build, `sitemap.xml`, `robots.txt`, security headers and a Hummingbird 2 server, plus the later phase 1 additions: route history, typed fragments, budgets and conditional requests. The client and Wasm targets come in phase 5, and the `wasm-split-spike/` folder is a separate spike.

## Run it

You need Swift 6.4 or later on macOS 15+. Both toolchains were tested: the Xcode Swift 6.4 on `PATH`, and swift.org 6.4.1.

```bash
swift build
```

```bash
swift test
```

Write the sample site to `dist/`:

```bash
swift run SampleSite build
```

Development server: renders every route, prerendered and on-demand, on each request, so edits show without a build:

```bash
swift run SampleSite serve --port 8080
```

Production server: serves the prebuilt `dist/` for prerendered routes and renders only on-demand routes. Run `build` first; `--dist` defaults to `dist`:

```bash
SWIFT_ASTRO_STAGE=production swift run SampleSite serve --dist dist
```

- `build --out <dir>` writes to another directory. The builder deletes and rewrites only directories it created itself; it checks for a `.swift-astro-build` marker file.
- `build --previous <dir>` points at the last deploy's output, so the build can warn about URLs that left the sitemap. Without it, the build reads the `sitemap.xml` already in the output directory before replacing it.
- The build prints each route's weight (compressed HTML, CSS, JS, Wasm, images, request count, largest contributors), how it was compressed, the redirects, the headers, and any warnings.
- `SWIFT_ASTRO_STAGE=production|staging|development` sets the stage. Outside production, `robots.txt` disallows everything, responses carry `X-Robots-Tag: noindex`, and neither HSTS nor `upgrade-insecure-requests` is sent. `serve` defaults to `development` so plain-http localhost works; only `production` serves from `dist/`.
- Snapshot tests compare against `Tests/SampleSiteTests/__Snapshots__/`. If a snapshot is missing, the test writes it and fails once. To accept changes, run `SNAPSHOT_RECORD=1 swift test`.
- To build with a specific toolchain, run `~/Library/Developer/Toolchains/swift-6.4.1-RELEASE.xctoolchain/usr/bin/swift build`.

`dist/` contains one `index.html` per prerendered route (`/posts/hello-world/` becomes `posts/hello-world/index.html`). It also has `404.html`, hashed assets in `_astro/`, `sitemap.xml` and `robots.txt`. For Netlify or Cloudflare Pages it writes a `_headers` file (security headers, plus `Last-Modified` per dated page) and a `_redirects` file. Each literal old URL also gets a meta-refresh page, for hosts that read neither file. The `.swift-astro-build` marker holds the page index (ETag and content date per page) that the production server reads.

## Layout

| Target | Role |
| --- | --- |
| `SwiftAstroShared` | Shared module, no Foundation: `Routable`, `Rendering` (`.prerender` / `.onDemand`), `RouteLocation`, route history, `Fragment`/`PageAnchor`, percent-encoding, SHA-256 |
| `SwiftAstro` | Server target: `PrerenderedPage`, `OnDemandPage`, `PageMeta`, `PageKind` JSON-LD, `Site`, typed elements, `RawHTML(unsafe:)`, static build, sitemap, robots, security headers, budgets, `SiteServer` (development and prebuilt) and the Hummingbird adapter, `SiteCommand` |
| `CZlib` | System zlib, for budget measurement where brotli is unavailable |
| `SwiftAstroTesting` | `render(_:at:in:)`, `checkEveryRoute(_:)`, `SchemaOrgValidator`, `snapshotMismatch(_:named:)` |
| `SwiftAstroPlugin` + `SwiftAstroCodegen` + `SwiftAstroCodegenCore` | Build-tool plugin, no macros and no swift-syntax. Per target it generates the route enum from `routes.manifest`, `PublicAsset` symbols (content hash, SRI `integrity`, hashed `/_astro/` URL) from `Public/`, and the `Link`/`PageMeta` typealiases; it fails the build on a disallowed `import Elementary` |
| `Examples/SampleShared` | The sample's `routes.manifest` (the generated `Route` enum), route history and posts, which a future client target can share |
| `Examples/SampleSiteKit`, `Examples/SampleSite` | The sample site: home (collection), three posts (articles), about (profile), search (on-demand), not-found |

## Authoring in brief

Routes are one table, `routes.manifest`, in the module that owns the route enum. The build plugin generates `enum Route: Routable` with its cases, `location`, `init?(location:)` and `rendering`:

```
enum Route
# case    shape                   options
home      /
post      /posts/:slug
archive   /archive/:year:Int
search    /search?q=:query        on-demand
```

Path slots are `:name` (`String`) or `:name:Int`; query items are `key=:name` (`String?`) or `key=:name:Int` (`Int?`). Cases are tried in order. A duplicate case, a reused name, or a case an earlier one always shadows is an error at the manifest line. The target excludes the file (`exclude: ["routes.manifest"]`) and uses the plugin. History and other members stay in Swift extensions.

Because the route type is named `Route`, the plugin also writes the site target's `Link` and `PageMeta` typealiases. Pages are `PrerenderedPage` or `OnDemandPage`:

```swift
struct PostPage: PrerenderedPage {
    let post: Post
    enum Anchors: String, PageAnchor { case discuss }           // linkable headings

    var meta: PageMeta {
        PageMeta(title: post.title, description: post.summary,
                 canonical: .post(slug: post.slug),
                 schema: .article(headline: post.title, published: post.date))
    }
    var content: some HTML {
        Article {
            Heading(post.title)                                 // h1; the level comes from nesting
            Time(post.date)
            for paragraph in post.body { p { paragraph } }      // escaped
            Section { Heading("Discuss this post", id: Anchors.discuss) }
            Link(to: .home) { "All posts" }                     // aria-current when on /
        }
    }
    static func routes(in site: Site<Route>) -> [Route] { Post.all.map { .post(slug: $0.slug) } }
    static func load(_ route: Route, in context: PrerenderContext<Route>) throws -> PostPage {
        guard case .post(let slug) = route, let post = Post.find(slug) else { throw PageError.notFound }
        return PostPage(post: post)      // context has no `request`: reading one does not compile
    }
}

struct SearchPage: OnDemandPage {
    static func load(_ route: Route, in context: RequestContext<Route>) -> SearchPage { … context.request … }
}

// Elsewhere: Link(to: .post(slug: "hello-world"), fragment: PostPage.Anchors.discuss) { "Discuss" }
```

`Site(pages:page:layout:notFound:...)` ties the pages together. The `page:` closure is an exhaustive `switch` from route to page type, so a new route case does not compile until it has a page. See `Examples/SampleSiteKit/SampleSite.swift`.

## What the build checks

The build collects every problem and fails with the full list:

- a page's `routes` lists a route that `Site.page` sends to a different page;
- a route's rendering mode does not match its page kind (a `.prerender` route rendered by an `OnDemandPage`, or the reverse), or a page conforms to `Page` without choosing a kind;
- two pages produce the same path;
- a prerendered route has query parameters;
- a page throws while prerendering, including `PageError.notFound` and `.unauthorized`;
- a `Link` points to a prerendered route that no page builds;
- a `noindex` page is also disallowed by `robots.txt`, so crawlers would never see the `noindex`;
- a route-history pattern collides with a current route, a history entry is listed twice, or a literal entry redirects to a route no page builds;
- a redirect chain loops (chains that do not loop are flattened to one hop);
- a `Link(to:fragment:)` names a page's `Anchors` but its route renders with a different page type, points to a heading id the target page does not render, or a page uses the same heading id twice;
- a route goes over an `.error` budget. Budgets at `.warning` severity are reported as warnings and do not fail the build.

The build plugin adds two checks before Swift compiles: errors in `routes.manifest`, and a site file that imports Elementary without an `EscapeHatches.txt` entry.

The build also warns when a URL from the previous deploy's sitemap no longer resolves to a page and no history entry covers it.

Redirects use 308 for permanent and 307 for temporary moves everywhere: route history, `PageError.redirect`, the trailing-slash redirect, and the `_redirects` file. Static hosts without a redirect file get meta-refresh pages.

## Route history, fragments, budgets, conditional requests

These follow the DESIGN.md sections of the same names (Site plumbing, Budgets, Caching).

```swift
extension Route {
    static let history: [RouteChange] = [
        .renamed(from: "/blog/:slug") { .post(slug: $0["slug"]) },
        .removed("/promo", redirectTo: .home),
    ]
}

// Per page type: the usual case.
enum Anchors: String, PageAnchor { case discuss }           // inside PostPage
Link(to: .post(slug: "hello-world"), fragment: PostPage.Anchors.discuss) { "Discuss" }

// Site-wide, for an anchor shared across pages or set by content.
extension Fragment {
    static let linkChecking = Fragment("link-checking", aliases: ["checking"])
}
Heading("How links are checked", id: .linkChecking)   // <h2 id="link-checking"><span id="checking"></span>…
Link(to: .post(slug: "typed-routes"), fragment: .linkChecking) { "How links are checked" }

Site(..., budgets: Budgets(
    default: Budget(html: .kb(60), css: .kb(30), js: .kb(0), wasm: .kb(0), images: .kb(500), requests: 20, severity: .error),
    overrides: [.route(.playground, js: .kb(5), wasm: .kb(90), reason: "Interactive demo island")]
))
```

- **Route history.** `RouteChange` is a typealias on `Routable`, so the spelling above compiles exactly as in DESIGN.md. The server answers old URLs with a 308. The static build writes `_redirects` lines with 308, and `/blog/:slug /posts/:slug/` comes from running the closure on `:slug` placeholders. Literal old URLs, and old URLs found in the previous sitemap, also get meta-refresh pages.
- **Fragments.** Heading ids are explicit, through `Heading(…, id:)`, from the page's `Anchors` enum or a site-wide `Fragment`. A `PageAnchor` can return `aliases`, and each alias is rendered as an empty `<span id>` inside the heading, so old deep links still land on it. `checkEveryRoute` runs the same fragment check, on-demand pages included.
- **Budgets.** Each route's weight is its brotli-compressed document plus the site-wide stylesheets and favicon. Phase 1 has no per-page images or scripts yet. Every sample page is about 1 KB of HTML, 0.4 KB of CSS and 3 requests, with JS and Wasm at zero.
- **Conditional requests.** Every page and hashed asset gets an `ETag`. Pages whose content has a date (an article's modified or published date, or `PageMeta(lastModified:)`) also get `Last-Modified`. The server answers `If-None-Match` (weak or strong match, `*`) and, when no `If-None-Match` is sent, `If-Modified-Since` with a 304. The production server takes both values from the build's page index, so it never renders a prerendered page. On static hosts, the host generates its own ETags and `_headers` supplies `Last-Modified`.

## Decisions from phase 1 (2026-10-16)

DESIGN.md records eight decisions on the questions this package raised. Here is what was built for each, and the test that holds it.

1. **Route table: option (a), a manifest the build plugin turns into code.** Both options were prototyped:
   - (a) `routes.manifest`, compiled by `SwiftAstroCodegenCore.RouteManifest`, is what the sample uses;
   - (b) a Swift value pairing each case with its shape lives in `Tests/SwiftAstroCodegenTests/RouteTableValuePrototype.swift`.

   Option (b) is clean in one direction, because enum cases are functions (`Route.post` is `(String) -> Route`). Going back from a value to its URL, though, needs to destructure a case, which Swift cannot do generically without macros. The prototype has to use `Mirror`: case names are matched as strings at runtime (its test shows that a misspelled name compiles), and reflection is unavailable in Embedded Swift, which the shared module must support for islands in phase 5. Option (a) generates a plain `switch` and `if` chain for both directions, with no reflection. It works in Embedded Swift, checks shadowed or duplicate shapes at the manifest line, and lets the plugin know the enum's name (which decision 2 needs).

   The costs of (a): the case list lives outside Swift, so jump-to-definition lands in generated code, and parameter types are limited to `String`, `Int` and their optionals. History and other members stay in Swift extensions. `checkEveryRoute` still tests the round trip for every reachable route.

   *Tests:* `RouteManifestTests` covers parsing, generated source, generated code type-checking with a round trip, and eight kinds of bad manifest; the sample tests cover the generated `Route`.
2. **Typealiases are generated.** The plugin writes `SiteTypes.swift` (`Link`, `PageMeta`) into a target that depends on SwiftAstro when the target or one of its dependencies has a `routes.manifest` whose enum is named `Route`, importing that module. A site with another name, or a hand-written route enum, writes the two lines itself. The sample's hand-written file is gone. *Tests:* `TypealiasTests`; the sample compiles only with the generated file.
3. **Per-page `Anchors`.** `Page` has `associatedtype Anchors: PageAnchor = NoAnchors`; `enum Anchors: String, PageAnchor` lists a page's heading ids, and a case can return `aliases`. `Heading(…, id: Anchors.x)` and `Link(to:fragment: PostPage.Anchors.x)` take them. The build checks that the link's route resolves (through `Site.page`) to the page type whose `Anchors` it named, and that the rendered page has the id. Duplicate ids are rejected. Site-wide `Fragment` symbols remain for shared anchors. *Tests:* `PageAnchorTests` (own anchor, another page's anchor, declared but not rendered, alias, `checkEveryRoute`) and the sample's link to `PostPage.Anchors.discuss`.
4. **`PrerenderedPage` and `OnDemandPage`.**
   - A prerendered `load` gets a `PrerenderContext` (site and route only), so `context.request` and `context.isPrefetch` do not compile.
   - An on-demand `load` gets a `RequestContext` with a non-optional `request`. `sitemapRoutes(in:)` lets on-demand routes opt into the sitemap.
   - The build and renderer reject a route whose `.prerender`/`.onDemand` mode does not match its page kind.

   *Tests:* `CompileTimeTests` type-checks snippets with the toolchain that built the tests. It shows that `context.request` and `context.isPrefetch` fail in a prerendered page and compile in an on-demand one, and that `HTMLRaw` and `b` are not in scope. `PageKindTests` covers the runtime mismatch.
5. **`import Elementary` fails the build.** The plugin's tool scans every Swift file of each target that uses the plugin. It catches any access level, attribute, or scoped import such as `import struct Elementary.HTMLRaw`. The build fails at the import line unless the file is listed in the target's `EscapeHatches.txt` as `Path/File.swift: reason`. An entry without a reason is an error, and an entry for a file that no longer imports Elementary is a warning. Verified end to end: adding `import Elementary` to `Examples/SampleSiteKit` makes `swift build` fail with that message. *Tests:* `ImportCheckTests`, including runs of the real `SwiftAstroCodegen` binary that exit 1 on a bad import and 0 for an allowlisted one.
6. **Production serves `dist/`.**
   - `SiteServer(site:prebuilt:)` serves prerendered routes, hashed assets, `robots.txt`, the sitemap and `404.html` from the built directory, and renders only on-demand routes.
   - ETags and `Last-Modified` come from the page index the build writes into `.swift-astro-build`. The server refuses to start without a build.
   - `SiteServer(site:)`, the development server, still renders every route per request. `serve` picks production when `SWIFT_ASTRO_STAGE=production`.

   *Tests:* `PrebuiltServerTests` (it edits a built file and sees the edit served) and the sample's production server test.
7. **Brotli budgets: the `brotli` binary, with fallbacks.** Measurement uses the first of these that is available, and the report names the method (`BuildReport.compression`):
   1. the `brotli` command-line tool at `-q 11`, run once per build over all files, which matches how static hosts precompress;
   2. Apple's Compression framework brotli, which only encodes at level 2 and so slightly overstates sizes;
   3. system zlib at level 6 through the `CZlib` system-library target, for Linux without the `brotli` package (`apt install brotli` gives the real number).

   I shelled out rather than adding a Swift package because I could not confirm a maintained Swift brotli encoder. The CLI is the reference implementation and is packaged on macOS (Homebrew) and every Linux distribution. *Tests:* `CompressionTests` (every method compresses, brotli is the default where present, brotli beats zlib on HTML, and the report records the method).
8. **308 and 307 everywhere.** Route history now answers with 308. `_redirects` writes 308 for permanent and 307 for temporary moves, for both history and `PageError.redirect`. The trailing-slash redirect was already 308. *Tests:* `RedirectCodeTests` (page redirects in both directions, on the server and in `_redirects`; history), `RouteHistoryTests.serverAnswersWith308`, and the sample's `/blog/…` redirect.

## JSON-LD validation (phase 1 gate)

The JSON-LD was checked offline with `SwiftAstroTesting.SchemaOrgValidator`. `swift test` runs it on every page of the sample site and on every `PageKind`, under both publisher types. For each page it checks that:

- the page has exactly one `application/ld+json` block, it is valid JSON, and its `@context` is `https://schema.org`;
- every `@type` is a known schema.org type, and every property is defined for that type or one of its ancestors;
- `@id` values are unique absolute URLs, and every `{"@id": …}` reference resolves inside the graph;
- dates are ISO 8601, and `url`/`sameAs` values are absolute;
- the properties Google requires are present (Article/BlogPosting: headline, a named author, datePublished; DiscussionForumPosting: author, datePublished, text; ListItem: position and url; HowTo: name and steps; ProfilePage: a named mainEntity; AggregateRating: value and count). Recommended properties are reported as warnings.

Result: every sample page passes with no errors. The only warning is "Google recommends image" on the three posts, because social images come in phase 2. A test also confirms that the validator catches a bad `@context`, an unknown type, an unknown property, a malformed date and a dangling `@id`.

**Limits of this check.** The type and property table is a hand-written subset of schema.org, covering only the types swift-astro emits. Google's rules come from memory of Search Central and were not re-checked against the current docs. **No online validator was run**, since that means submitting the pages to a third-party service. To get a second opinion:

1. Run `swift run SampleSite build`.
2. Paste the `<script type="application/ld+json">` block from `dist/index.html`, `dist/about/index.html` and `dist/posts/typed-routes/index.html` into https://validator.schema.org and https://search.google.com/test/rich-results (code snippet mode).
3. Expect 0 errors. The Rich Results Test should show "Article" for posts and may warn about the missing `image`.

## Deviations from DESIGN.md and open questions

1. **Typealiases are generated only for a manifest route enum named `Route`** (decision 2). The plugin cannot see Swift declarations, so a hand-written `enum Route` still needs the two typealias lines; the manifest is the signal. Generated files land in the plugin's work directory, so editors show them only after a build.
2. **The route table is a manifest** (decision 1, option (a); the reasons are above). Parameters are limited to `String`, `Int`, `String?` and `Int?`. Locale prefixes and typed query parameters with defaults (DESIGN's `case search(q: String, page: Int = 1)`) still need manifest syntax.
3. **Route-to-page mapping** is a `Site(page:)` closure plus a `pages` list used to enumerate routes. DESIGN does not say how pages are registered. The build now also checks that each route's rendering mode matches its page kind.
4. **Request access is split by protocol** (decision 4). A page that conforms only to `Page` compiles but fails the build with a message, since Swift cannot forbid conforming to a refined protocol's base. Rendering mode is still declared twice, once in the manifest and once by the page kind, and the build checks that they agree. Deriving one from the other is a possible follow-up.
5. **Headings.** `h1`–`h6` are not exported. `Heading` takes its level from nesting: a sectioning element (`Section`, `Article`, `Aside`, `Nav`) goes one level deeper only after a heading has appeared around it. That makes a post's `Article` title an `h1`, while cards in a section on the home page become `h3`. The DESIGN example uses lowercase `article`/`h1`.
6. **Escape hatch** (decision 5). Site code imports `SwiftAstro`, which re-exports only a curated set of Elementary elements, so `HTMLRaw` and Tier 3 tags (`b`, `i`, `u`, `s`, …) are not in scope. The plugin fails the build on `import Elementary` outside `EscapeHatches.txt`. The scan is line-based, so an import hidden inside a `/* */` block comment that spans lines would be flagged, not missed. Only targets that use the plugin are checked. If site targets enable `MemberImportVisibility`, modifiers such as `.attributes(...)` would need `import Elementary`, which would then have to be allowlisted; re-exporting those modifiers from SwiftAstro is the fix if that happens.
7. **Attribute escaping.** Elementary escapes `&` and `"` in attribute values and leaves `<` as is. That is safe inside quoted attributes per the HTML spec, but it means a raw grep for `<script` also matches `og:title` content. The JSON-LD block escapes `<`, `>`, `&`, U+2028 and U+2029.
8. **URL policy.** Paths end in `/` and canonical URLs are absolute. The `SwiftAstroTesting` sketch in DESIGN shows a relative `/posts/hello`. The server answers non-slash paths with a 308.
9. **Not done in phase 1** (listed in DESIGN's phase 1 rows, outside this task's scope): `Site(redirects:)` (route history covers renamed and removed routes), `500.html`, breadcrumbs from the route hierarchy, `hreflang` and String Catalogs, layout primitives, typed query parameters and cookies, per-page cache-policy overrides, the `Env` struct, `SwiftAstroTesting` header assertions, the meta-CSP fallback for hosts without a header file, content-model checks such as `li` only inside lists, and the 5,000-page benchmark.
10. **Security headers** follow the DESIGN defaults table. Because phase 1 ships no scripts, CSP uses `script-src 'none'`. `Integrity-Policy` names `endpoints=(default)` and `Reporting-Endpoints` only on the server, which serves `/_astro/reports`; static hosts get neither. As DESIGN notes, the header values come from memory and still need checking against MDN and OWASP.
11. **Robots and sitemaps.** The AI-crawler user-agent tokens and the sitemap limits are from memory. DESIGN asks for a check against Google Search Central before the phase 1 gate; that check has not been done. The sitemap leaves out `noindex` pages and routes that robots disallows; on-demand routes appear only when their page lists them in `sitemapRoutes(in:)`.
12. **`SiteLayout` uses `pageHeader`/`pageFooter`** rather than `header`/`footer`, because those names would shadow the elements inside the layout.
13. **Production serves `dist/`, development renders** (decision 6). The production server reads files from disk on each request, with no in-memory cache. Hashed assets come from `dist/_astro/` and fall back to the resource bundle. A prerendered route missing from `dist/` gets the built 404 rather than a render. Prerendered and on-demand routes also differ in cache headers (`public, max-age=0, must-revalidate` with an ETag, versus `private, no-cache`).
14. **Linux is untested.** The code avoids CryptoKit and ImageIO (SHA-256 is pure Swift), but the build has only run on macOS.
15. **Anchors are declared per page type** (decision 3), not generated by the plugin, so a page's `Anchors` enum and its `Heading(…, id:)` calls can drift. The build catches a declared anchor that a link uses but the page does not render, though not an unused case. The owner check runs at build time rather than compile time, because `Link(to:)` resolves the page type from a runtime route value. Headings without an `id:` get no automatic id.
16. **Budgets measure brotli** (decision 7) through the `brotli` binary when present, else Apple's level-2 brotli, else zlib. The method is reported, so numbers from different machines are not silently compared. Phase 1 has no images, scripts or islands to measure, so only HTML, CSS and the favicon count. The favicon counts as a request but not against the image budget. Lazy images, third-party resources, and comparing against the previous build in CI are not implemented. `Severity` is meant to be shared with the accessibility checks when they land.
17. **Route history limits.** Collision checks for patterns with captures cover two cases: the placeholder form parses as a current route, or a built route matches the pattern. A pattern that only overlaps an on-demand route with different literals is not caught. For a pattern entry, the target cannot be checked until a concrete old URL is known (from the previous sitemap). The sitemap-diff warning needs the previous deploy's output on disk; fetching the live sitemap is not implemented. All redirects now use 308 or 307 (decision 8). Hosts that read `_redirects` honour those codes, and meta-refresh pages have no status code at all.
