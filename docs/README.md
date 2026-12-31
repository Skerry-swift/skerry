# Skerry: phases 1 to 4 (page core, assets, forms and actions, server data, content and live updates)

This is the long version: how each part works, how it was measured and why. To learn Skerry, start with [the documentation](https://skerry-swift.github.io/docs/), which has a short page for each task.

## Getting started

From an empty folder to a site running in your browser. No web experience is assumed; every command below is meant to be copied as it is.

**1. Install.** You need Swift 6.4 or later: Xcode on macOS 15 or later, or the swift.org toolchain on Linux. Check with `swift --version`. Then clone the release for the tool that creates sites (Git mentions a "detached HEAD", which is fine here):

```bash
git clone --branch 0.2.1 --depth 1 https://github.com/Skerry-swift/skerry.git
```

**2. Create a site.** From the same folder, pick a template: `landing` (a one-page product site), `blog`, `docs` (a sidebar and topic pages) or `app` (home, support and privacy pages for an iPhone or Mac app):

```bash
swift run --package-path skerry skerry new my-site --template landing
```

This builds the `skerry` tool from the clone (7 s the first time on an M-series Mac) and writes `my-site/`: a Swift package with the site, its tests, a stylesheet, a `.gitignore` and a README that explains each file. The package gets Skerry from GitHub, so once the site exists you can move or delete the clone:

```swift
// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "my-site",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/Skerry-swift/skerry.git", .upToNextMinor(from: "0.2.1")),
    ],
    targets: [
        // The site: routes, pages, layout and the files in Public/.
        .executableTarget(
            name: "MySite",
            dependencies: [
                .product(name: "Skerry", package: "skerry"),
            ],
            // The build plugin reads routes.manifest and generates `enum Route`, and turns
            // each file in Public/ into a typed asset such as `.stylesCss`.
            exclude: ["routes.manifest"],
            resources: [.copy("Public")],
            plugins: [
                .plugin(name: "SkerryPlugin", package: "skerry"),
            ]
        ),
        .testTarget(
            name: "MySiteTests",
            dependencies: [
                "MySite",
                .product(name: "SkerryTesting", package: "skerry"),
            ]
        ),
    ]
)
```

`.upToNextMinor(from: "0.2.1")` means the newest 0.2 version when the site is first built. SwiftPM keeps that version, recorded in `Package.resolved`, until you run `swift package update`, which takes newer patches such as 0.2.2. A 0.2 may break a site, so you move to it by changing the number; [the changelog](../CHANGELOG.md) says what changed. To build a site against a copy of Skerry you are changing, add `--skerry <path to the copy>` to the command.

The whole program is:

```swift
import Foundation
import Skerry

// swift run skerry dev        serve at http://127.0.0.1:4321/ while you edit
// swift run skerry build      write the finished site to dist/
// swift run skerry preview    serve dist/ the way Cloudflare or Netlify will
let site = makeSite(url: ProcessInfo.processInfo.environment["SITE_URL"] ?? "https://example.com")
exit(await SiteCommand.run(site))
```

Every template is static: it depends on Skerry alone, not on the server package, so it compiles quickly and deploys to any static host.

**3. Run it while you edit.**

```bash
cd my-site
swift run skerry dev
```

Open http://127.0.0.1:4321/. The first run fetches and compiles Skerry (10 s on an M-series Mac; expect longer on older machines). The page follows when you save: in well under a second for the stylesheet, other files in `Public/` and Markdown in `Content/`, and after a compile (about 3 s) for a Swift file or `routes.manifest`. Stop it with Control-C.

`skerry` is the tool that comes with skerry: `swift run` builds it the first time, then it runs `swift build` for the site as you would. `swift build` and `swift test` work in another terminal while `dev` runs; they wait only while it rebuilds.

**4. Test it.**

```bash
swift test
```

The template's tests render every page, validate its structured data and check its security headers.

**5. Build the finished site.**

```bash
SITE_URL=https://www.example.com swift run skerry build
```

This compiles in release mode and writes `dist/`: one `index.html` per page, hashed CSS and images, `sitemap.xml`, `robots.txt`, and `_headers` and `_redirects` files carrying the security headers, cache rules and redirects. `SITE_URL` is the address the site will live at; canonical links and the sitemap use it.

**6. Preview it.**

```bash
swift run skerry preview
```

This serves `dist/` at http://127.0.0.1:4321/ and applies `_headers` and `_redirects` the way Cloudflare Pages and Netlify do, so the Content Security Policy, cache headers and redirects behave as they will once deployed. Unlike `python3 -m http.server`, a blocked inline style or a broken redirect shows up here.

**7. Deploy.** Upload `dist/` to Cloudflare Pages or Netlify, which both read `_headers` and `_redirects`. Their build machines have no Swift, so build on your Mac or in GitHub Actions and upload the folder; [`Examples/CI/github-actions.yml`](../Examples/CI/github-actions.yml) builds with a cached `.build`. Guided `deploy setup` and `deploy check` commands are planned (DESIGN.md, Guided deploys).

The rest of this README is the framework's design record: what each phase built, how it was measured and where it departs from DESIGN.md.


> **Compatibility note (phase 1 leftovers).** `ul`, `ol` and `li` are now typed: `li` is not `HTML`, so it compiles only directly inside `ul { }` or `ol { }`, and those take only `li`. Build items with `for` loops; `ForEach { li … }` and `li` outside a list no longer compile. `Site(...)` gained `error:` and `staticHeaders:`, both with defaults. The `_headers` file now sets `Cache-Control` per page instead of on `/*`. `routes.manifest`, `PrerenderedPage` and the rest of `Site` are unchanged.

This package is phases 1 and 2 of the framework described in [`../DESIGN.md`](../DESIGN.md). Phase 2 (assets) adds responsive images encoded with libvips and self-hosted fonts with metric-matched fallbacks; see [Images and fonts](#images-and-fonts-phase-2). Phase 1 covers pages, typed routes, head and SEO metadata, and one JSON-LD `@graph` per page. It also has a static build, `sitemap.xml`, `robots.txt`, security headers and a Hummingbird 2 server (behind the package's `Server` trait), plus the later phase 1 additions: route history, typed fragments, budgets and conditional requests. The client and Wasm targets come in phase 5, and the `wasm-split-spike/` folder is a separate spike.

## Run it

You need Swift 6.4 or later, on macOS 15+ or Linux. Three toolchains were tested: the Xcode Swift 6.4 on `PATH`, swift.org 6.4.1 on macOS, and the official `swift:6.4` Docker image (Swift 6.4.1, aarch64 Ubuntu).

On Linux, install `zlib1g-dev` (already in the `swift` images). Optionally install `brotli`, so budgets are measured with brotli instead of zlib.

Image encoding with libvips is a separate package in its own repository, [`skerry-images`](https://github.com/Skerry-swift/skerry-images). That package and the sample site's executable need libvips; the core package, its tests, and sites that render no `Image` don't. On macOS:

```bash
brew install vips
```

On Debian or Ubuntu, with the AV1 encoder plugin that AVIF output needs:

```bash
apt-get install -y --no-install-recommends libvips-dev libheif-plugin-aomenc
```

To run the suite in Docker without touching the macOS `.build`:

```bash
docker run --rm -v "$PWD":/src -v skerry-linux-build:/build -w /src swift:6.4 swift test --scratch-path /build
```

The libvips encoder's tests, run against this copy of Skerry:

```bash
cd "$(./scripts/images-package.sh)" && swift test
```

```bash
swift build
```

```bash
swift test
```

The sample site's executable is a package of its own, [`Examples/SampleSite`](../Examples/SampleSite), because it encodes images with libvips; its pages (`SampleSiteKit`) and tests are in the core package. From the top of the repository, write the sample site to `dist/`:

```bash
swift run --package-path Examples/SampleSite SampleSite build
```

Development server: renders every route, prerendered and on-demand, on each request, so edits show without a build:

```bash
swift run --package-path Examples/SampleSite SampleSite serve --port 8080
```

Production server: serves the prebuilt `dist/` for prerendered routes and renders only on-demand routes. Run `build` first; `--dist` defaults to `dist`:

```bash
SKERRY_STAGE=production SESSION_KEY="$(openssl rand -base64 32)" swift run --package-path Examples/SampleSite SampleSite serve --dist dist
```

- `build --out <dir>` writes to another directory. The builder only touches directories it created, which it recognises by the `.skerry-build` marker file. It updates them in place: unchanged files are left alone, and files a previous build wrote that this one did not are removed.
- `build --previous <dir>` points at the last deploy's output, so the build can warn about URLs that left the sitemap. Without it, the build reads the `sitemap.xml` already in the output directory before replacing it.
- The build prints each route's weight (compressed HTML, CSS, JS, Wasm, images, request count, largest contributors), how it was compressed, the redirects, the headers, and any warnings.
- The sample reads its configuration through `Env` at startup (`SampleEnv`): `SKERRY_STAGE`, `SITE_URL` (default `https://fieldnotes.example`) and the optional secrets `NEWSLETTER_API_KEY`, `SESSION_KEY`, `API_KEY`, which turns on the JSON API, and `EDITOR_PASSWORD`, which lets someone sign in at `/sign-in/`. A production `serve` needs `SESSION_KEY`, at least 32 characters (`openssl rand -base64 32`), because the sample has a form. A malformed value stops the process with exit code 78 and lists every problem.
- `SKERRY_STAGE=production|staging|development` sets the stage. Outside production, every response (pages, assets, `robots.txt`, redirects, errors) carries `X-Robots-Tag: noindex`, and `robots.txt` allows crawling, because a crawler that may not fetch a URL never sees its noindex and can still index it when something links to it. With `.metaFallback`, pages also get `<meta name="robots" content="noindex">`. Neither HSTS nor `upgrade-insecure-requests` is sent outside production. **Put staging behind authentication too**: noindex keeps pages out of search results, not out of reach. `serve` defaults to `development` so plain-http localhost works; only `production` serves from `dist/`.
- Snapshot tests compare against `Tests/SampleSiteTests/__Snapshots__/`. If a snapshot is missing, the test writes it and fails once. To accept changes, run `SNAPSHOT_RECORD=1 swift test`.
- To build with a specific toolchain, run `~/Library/Developer/Toolchains/swift-6.4.1-RELEASE.xctoolchain/usr/bin/swift build`.

`dist/` contains one `index.html` per prerendered route (`/posts/hello-world/` becomes `posts/hello-world/index.html`). It also has `404.html`, `500.html`, hashed assets in `_skerry/`, `sitemap.xml`, `robots.txt` and the site's generated files, such as `feed.xml`. For Netlify or Cloudflare Pages it writes a `_headers` file (security headers on `/*`; `Cache-Control`, plus `Last-Modified` for dated pages, per page) and a `_redirects` file. For hosts that read no header file, `Site(staticHeaders: .metaFallback)` puts the CSP and referrer policy in `<meta>` tags instead, skips `_headers`, and the build lists every header it could not apply. Each literal old URL also gets a meta-refresh page, for hosts that read neither file. The `.skerry-build` marker holds the page index (ETag and content date per page) that the production server reads.

## Developing and deploying

Compiling is the slow part of a skerry build: a cold release compile of the 5,000-post benchmark site takes about 15–18 s on an M5. Rendering is fast once compiled. Two habits keep the compile out of the way.

**While editing, run a debug build of the server.** `swift run SampleSite serve` (from `Examples/SampleSite`) builds in debug (the SwiftPM default) and renders each page when it's requested. On the benchmark site:

| | Debug | Release |
| --- | --- | --- |
| Cold compile | 7.6 s | 15–18 s |
| Rebuild after editing one line of site code | 1.9 s | 2.8–3.5 s (5–6 s when SwiftPM re-reads the manifests) |
| Render one page (CPU, approximate) | about 25 ms | under 1 ms |
| Full `build` of 5,000 pages | 15 s | 0.7 s |

A debug binary renders about 20 times slower. That's fine for `serve`, which renders one page at a time, but not for building a whole large site; `build` prints a notice when it runs from a debug binary. The slowdown comes from unoptimized generic code, reference counting and the pure-Swift SHA-256 for ETags.

**For production, CI and large builds, compile in release and cache `.build`.** [`Examples/CI/github-actions.yml`](../Examples/CI/github-actions.yml) is a GitHub Actions workflow:
- it builds in the `swift:6.4` container;
- it caches `.build`, keyed on `Package.resolved`, the toolchain and the OS;
- it runs `build`, then uploads `dist/`.

A restored cache compiles nothing that hasn't changed, even though a fresh checkout gives every source file a new timestamp. Simulated on the benchmark site:

| Release build | macOS (Xcode Swift 6.4) | Linux (`swift:6.4` image) |
| --- | --- | --- |
| Cold, no cache | 28 s | 32 s |
| Cache restored after a fresh checkout | 2.6 s | 10 s |
| No-op rebuild | 1.6 s | 2.0 s |
| Edit one line after a restore | – | 2.8 s, and the edit appears in the output |

- **Linux** re-plans and re-links every module after a restore, without recompiling, which is why it takes 10 s rather than 2 s.
- **SwiftPM's deprecated `--build-system native`** recompiled 45 files after a restore, so the default build system is the one to use.
- **Size:** the cache was 420–530 MB.
- **How this was tested:** a fresh checkout was simulated by giving every file a new timestamp and restoring `.build` from an archive. The same recipe runs as this repository's CI ([`.github/workflows/ci.yml`](../.github/workflows/ci.yml)), on GitHub's `ubuntu-latest` runner in the `swift:6.4` container, building the package with its tests in debug (a second job builds `skerry-server` and the sample site): 3 min 15 s cold, and 33 s with the cache restored (2026-10-20). All tests pass there.

**Where the rest of an incremental build goes.** Release builds of the benchmark site, three runs each in two interleaved rounds, on AC power throughout, measured on 2026-10-19 with [`benchmarks/server-split-bench.sh`](../benchmarks/server-split-bench.sh). The earlier column is the package as it was, with `SkerryServer` as a target here; the later one is after the server moved to its own package, `skerry-server`:

| | Server target in this package | Server in `skerry-server` |
| --- | --- | --- |
| Remote packages resolved | 26 | 2 |
| Cold, including fetching dependencies | 25 s | 17 s |
| No-op rebuild | 1.8–2.4 s | 1.0–1.3 s |
| Edit one line | 3.1–3.3 s | 2.2–2.3 s |
| Rebuild with manifests re-read (`--manifest-cache none`) | 5.6–6.2 s (one run 8.3 s) | 1.6–2.0 s |
| Load the package graph alone (`show-dependencies`) | 4.1–4.8 s (one run 6.7 s) | 0.9–1.1 s |

- **Hummingbird's dependency graph was the biggest fixed cost**, so the server now lives in its own package. The benchmark site never imports the server, but SwiftPM still resolved and evaluated the manifests of the 24 packages Hummingbird and swift-http-types bring in, on every build where its manifest cache missed. A static-only site now saves about 0.9 s on every build and about 4 s whenever manifests are re-read. A site that serves depends on both packages and still pays that cost.
- **Back in this package, behind a trait (2026-12-23).** The server and databases returned as targets whose dependencies are skipped while their traits are off. The benchmark site still resolves two packages, and its release builds take as long as with separate packages, whether Skerry is used by path or from a tag: 28 s cold (medians of three), 3.5 s after a one-line edit and 1.5 s for a no-op (medians of six), interleaved on AC power. The cold build was about 22 s in October on the same Mac and Xcode; it grew with the core module, from 4,079 to 7,146 lines, and no single commit is behind it. Debug cold builds, which `skerry dev` uses, stayed at about 13 s.
- **Earlier figures.** The proposal measured a trimmed copy of the package without the server: no-op 0.8–1.3 s, edit 2.0–2.2 s. The real split lands close to that. The earlier script never restored `Pages.swift` between edits, so a second round in the same site directory redeclares a constant and every edit build fails early; if the earlier second round reused its directory, its edit times are too low. The script now restores the file before each edit and marks failed builds; the raw results are in [`benchmarks/results-after-fixes/server-split-after.txt`](../benchmarks/results-after-fixes/server-split-after.txt).
- **The codegen plugin is not the cost.** The tool runs in under 10 ms. Building it takes about 4 s from scratch, in parallel with larger modules, so shipping it prebuilt would save at most a second or two of a cold build.
- **The compile itself is small.** The site's own module compiles and links in well under a second; most of an edit build is SwiftPM planning and the plugin sandbox.

A change to a Markdown file in `Content/` compiles no Swift: `swift build` copies the folder and `build` renders the pages.

## Layout

Two packages. A static-only site depends on `skerry`, uses the `Skerry` product and calls `SiteCommand.run(site)`, which can `build`. The localhost server behind `dev` and `preview` is in the `skerry` tool, not in the site, so a static site never compiles it. A site that also serves turns on the package's `Server` trait, uses the `SkerryServer` product and calls `ServerCommand.run(site)` instead; the sample's executable does this. A site with a database turns on `Database` and uses `SkerryDatabase`:

```swift
.package(url: "https://github.com/Skerry-swift/skerry.git", .upToNextMinor(from: "0.2.1"), traits: ["Server", "Database"]),
```

A site with Markdown content turns on `Content` and uses `SkerryContent`. Without its trait, each product holds only an error saying which trait to turn on. The traits keep Hummingbird, SwiftNIO (with SSL and HTTP/2), swift-crypto and swift-certificates out of static-only builds, and also keeps SwiftPM from resolving and loading the manifests of their packages on every build (see "Where the rest of an incremental build goes"). Sites that render `Image` also depend on the second package, `skerry-images`, for the libvips encoder:

```swift
.package(url: "https://github.com/Skerry-swift/skerry-images.git", .upToNextMinor(from: "0.2.0")),
```

It depends on Skerry by URL too, so both share one copy. If your site uses a local copy of Skerry instead, that copy stands in as long as its folder is named `skerry`, and SwiftPM warns that it made the swap. A trait is not enough there, because SwiftPM evaluates a system library's pkg-config tree on every build of any package graph that declares it, used or not: with the encoder in this package, every site's no-op build took about 2 s longer, images or not. `PackageLayoutTests` checks that the package resolves only Elementary with its traits off and has no libvips target, and builds the static sample kit in its own scratch directory, failing if any server-stack module is compiled.

| Target | Role |
| --- | --- |
| `SkerryShared` | Shared module, no Foundation: `Routable`, `Rendering` (`.prerender` / `.onDemand`), `RouteLocation`, route history, `Fragment`/`PageAnchor`, percent-encoding, SHA-256 |
| `Skerry` | Core and static build, with no networking dependencies, and a `SiteExtension` point that feature modules such as `SkerryAssets` plug into: `PrerenderedPage`, `OnDemandPage`, `PageMeta`, `PageKind` JSON-LD and `extraSchema:` nodes, `Site`, typed elements, layout primitives, `RawHTML(unsafe:)`, the static builder, sitemap, robots, security headers, budgets, the socket-free `SiteServer` (development and prebuilt), and `SiteCommand` (`build`). Static-only sites depend on this alone. |
| `SkerryServer` (trait `Server`) | The Hummingbird 2 HTTP server: `serve(_:host:port:)` and `ServerCommand.run(site)`, which is `SiteCommand` with `serve` wired up. Turn the trait on only for `serve` or on-demand routes in production. It brings Hummingbird, SwiftNIO and swift-http-types. |
| `CZlib` | System zlib, for budget measurement where brotli is unavailable |
| `SkerryAssets` | `Image`, `ImageAsset`, `FontFamily`, `FontFile`, the encoded-variant cache and the asset build and server steps, plugged into the core as a `SiteExtension`. Only sites with an `Assets/` folder depend on it. Also `PlaceholderImageEncoder`, for building sites with images in tests without libvips |
| `SkerryActions` | `Form`, `Action`, `FormInput`, `FormError`, `Session`, the CSRF and spam checks and the form enhancer, plugged into the core as a `SiteExtension`. Only sites whose on-demand pages take form posts depend on it |
| `SkerryLive` | `Live` and `LiveUpdates`: parts of on-demand pages that follow their tags over server-sent events, plugged into the core as a `SiteExtension`. Only sites that use them depend on it |
| `SkerryDatabase` (trait `Database`) | `context.db`: SQLite and Postgres, migrations and temporary databases for tests, behind a trait so only sites with a database resolve the drivers and SwiftNIO |
| `SkerryContent` (trait `Content`) | `Collection`, its Markdown files with typed frontmatter, and `Markdown` as page content, behind a trait so only sites with content fetch and compile swift-cmark and Yams |
| `SkerryImages` + `CVips` (package [`skerry-images`](https://github.com/Skerry-swift/skerry-images)) | The libvips encoder (`site.imageEncoder = .libvips`), in its own package so only sites with images link libvips or evaluate its pkg-config. `CVips` is the system library through pkg-config, with a header of small inline C functions, because libvips takes its options as variadic arguments that Swift cannot pass |
| `SkerryTesting` | `render(_:at:in:)`, `checkEveryRoute(_:)`, `SchemaOrgValidator`, `snapshotMismatch(_:named:)` |
| `SkerryHTTP` | A dependency-free HTTP/1.1 server on POSIX sockets for localhost, and `StaticSitePreview`, which serves a built folder with its `_headers` and `_redirects` applied as Cloudflare Pages does. Only the `skerry` tool depends on it; `Skerry` does not, so sites never compile it |
| `SkerryScaffold` + `SkerryCLI` (product `skerry`) | The project templates and the `skerry` tool: `new <name> --template landing\|blog\|docs\|app`, and in a project `dev`, `build` and `preview`, plus `templates`. It does not depend on `Skerry`, so it builds in seconds |
| `SkerryPlugin` + `SkerryCodegen` + `SkerryCodegenCore` | Build-tool plugin, no macros and no swift-syntax. Per target it generates the route enum from `routes.manifest`, `PublicAsset` symbols (content hash, SRI `integrity`, hashed `/_skerry/` URL) from `Public/`, `ImageAsset` and `FontFile` symbols from `Assets/` (dimensions and font metrics read in Swift), and the `Link`/`PageMeta` typealiases; it fails the build on a disallowed `import Elementary` |
| `Examples/SampleShared` | The sample's `routes.manifest` (the generated `Route` enum), route history and posts, which a future client target can share |
| `Examples/SampleSiteKit`, `Examples/SampleSite` | The sample site: home (collection), three posts (articles), about (profile), search, subscribe, readers, sign-in and account (on-demand), the thanks page, not-found. The kit is a library product here so its executable, a package of its own, can use it |

## Authoring in brief

Routes are one table, `routes.manifest`, in the module that owns the route enum. The build plugin generates `enum Route: Routable` with its cases, `location` and `init?(location:)`:

```
enum Route
# case    shape
home      /
post      /posts/:slug
archive   /archive/:year:Int
search    /search?q=:query
```

The manifest says nothing about rendering. A route is on demand when the page that renders it (`Site.page`) is an `OnDemandPage`, and prerendered when it is a `PrerenderedPage`; `site.rendering(of:)` reports which. See deviation 4 for why the page type is the source.

| Syntax | Generates | URL |
| --- | --- | --- |
| `:slug`, `:year:Int` (path) | `slug: String`, `year: Int` | `/posts/hello/`; an `Int` slot that does not parse does not match |
| `q=:query`, `n=:n:Int` (query) | `query: String?`, `n: Int?` | left out when nil |
| `page=:page:Int=1`, `sort=:sort=new` (query with default) | `page: Int = 1`, `sort: String = "new"` | left out when equal to the default; missing or malformed reads as the default |
| `locales en fr pt-BR` line, then `/:locale?/…` as the first segment | `enum SiteLocale` and `locale: SiteLocale = .en` as the first associated value | the default locale has no prefix (`/posts/hi/`), others do (`/fr/posts/hi/`); `/en/…` does not match |

The sample's search route is `search  /search?q=:query&page=:page:Int=1`, rendered by an `OnDemandPage`, which generates `case search(query: String?, page: Int = 1)`. Pages read `query` and `page` from the route, never from the query string. Locale support is deliberately minimal: there is a prefix and a list, but no `hreflang` alternates, per-locale sitemap entries or translated slugs, since i18n routing is not designed yet. Cases are tried in order. A duplicate case, a reused name, or a case an earlier one always shadows is an error at the manifest line. The target excludes the file (`exclude: ["routes.manifest"]`) and uses the plugin. History and other members stay in Swift extensions.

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
- a page conforms to `Page` without choosing `PrerenderedPage` or `OnDemandPage`;
- two pages produce the same path;
- a redirect in `Site(redirects:)` shadows a current route, repeats a path already redirected, or goes to a prerendered route no page builds;
- a prerendered route has query parameters;
- a page throws while prerendering, including `PageError.notFound` and `.unauthorized`;
- a `Link` points to a prerendered route that no page builds;
- a `noindex` page is also disallowed by `robots.txt`, so crawlers would never see the `noindex`;
- a page's HTML contains the value of an `Env` `Secret`;
- a link is nested inside another link, or an `Img` loads from an origin the CSP does not allow;
- a page has a second `application/ld+json` block (add nodes with `PageMeta(extraSchema:)` instead), two JSON-LD nodes share an `@id`, or a reference points at an `@id` the page does not have;
- an element has an inline `style` attribute, or the page has a `<style>` element, which the CSP's `style-src 'self'` would block in the browser (see Layout primitives);
- a `HeadMeta` tag sets something the framework owns, such as `description`, `viewport` or `og:title`;
- a route-history pattern collides with a current route, a history entry is listed twice, or a literal entry redirects to a route no page builds;
- a redirect chain loops (chains that do not loop are flattened to one hop);
- a `Link(to:fragment:)` names a page's `Anchors` but its route renders with a different page type, points to a heading id the target page does not render, or a page uses the same heading id twice;
- a route goes over an `.error` budget. Budgets at `.warning` severity are reported as warnings and do not fail the build.

The build plugin adds two checks before Swift compiles: errors in `routes.manifest`, and a site file that imports Elementary without an `EscapeHatches.txt` entry.

The build also warns when a URL from the previous deploy's sitemap no longer resolves to a page and no history entry covers it, and when a layout primitive declares a fixed width over 320 px (see Layout primitives).

`checkEveryRoute` in `SkerryTesting` now fails on the same render-time problems as the build (nested links, blocked image origins, JSON-LD, inline styles, reserved meta tags), so a site's tests and its build agree.

Redirects use 308 for permanent and 307 for temporary moves everywhere: route history, `PageError.redirect`, the trailing-slash redirect, and the `_redirects` file. Static hosts without a redirect file get meta-refresh pages.

## Route history, fragments, budgets, conditional requests

These follow the DESIGN.md sections of the same names (Site plumbing, Budgets, Caching).

```swift
extension Route {
    public static let history: [RouteChange] = [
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

## Redirects

Route history covers routes that were renamed or removed. `Site(redirects:)` covers every other URL that should send visitors somewhere: a short link, an old URL that never was a route, a campaign path, a page on another site.

```swift
Site(..., redirects: [
    .permanent("/feed.rss", to: .feed),                        // 308
    .permanent("/docs/v1/:page", to: { .doc(slug: $0["page"]) }),
    .temporary("/sale", to: .promo),                           // 307
    .external("/chat", to: "https://chat.example.com/invite"), // 307 unless permanent: true
])
```

- **Typed targets.** A target is a route case, or a closure from the pattern's `:name` captures to one. Only a redirect that leaves the site takes a URL string, and that string must be `https:` or `http:`.
- **The same outputs as route history.**
  - The server answers with 308 or 307, in development and production. Permanent redirects are cached for an hour; temporary ones send `Cache-Control: no-cache`.
  - `_redirects` gets one line per redirect, and a pattern maps through `:name` placeholders as in history: `/docs/v1/:page /docs/:page/ 308`.
  - Plain static hosts get a meta-refresh page for each literal path. A pattern gets one for each concrete old URL found in the previous sitemap.
  - Chains through page redirects (`PageError.redirect`) are flattened to one hop.
- **Build errors:**
  - a redirect whose path is a current route, or whose pattern matches one;
  - the same path declared twice, in `Site(redirects:)` or in route history;
  - a prerendered target that no page builds;
  - a loop. Typed targets and the shadowing check rule out loops through `Site(redirects:)` itself, and the flattening step still rejects loops through page redirects.
- **Not supported:** query strings or fragments in the path (the initializer rejects them), host or domain redirects, and splats (`/docs/*`).

*Tests:* `SiteRedirectTests` covers:
- 308 and 307 on the server, including a pattern and an external target, and on the prebuilt server;
- `_redirects` lines and meta-refresh pages;
- flattening through a page redirect;
- the four build errors, through both the build and `validateRouteHistory`;
- a collision with route history;
- a previous-sitemap URL that a pattern covers.

## Feeds and generated files

`Site(generatedFiles:)` declares text files the build writes at fixed paths after the pages, and the server serves the same bytes (from `dist/` in production, generated per request in development):

```swift
generatedFiles: [
    .feed(items: { _ in Post.all.map { FeedItem(route: .post(slug: $0.slug), title: $0.title, summary: $0.summary, published: $0.date) } }),
    .feed("/feed.json", format: .json, items: { _ in /* … */ }),
    .text("/humans.txt") { site in "Made by \(site.publisher.name)\n" },
    .json("/api/posts.json") { _ in Post.all.map(\.slug) },
]
```

- **Feeds.** `.feed` writes Atom 1.0 (the default, at `/feed.xml`), RSS 2.0 (`format: .rss`) or JSON Feed 1.1 (`format: .json`). Items are sorted newest first; each item's link and id are its route's absolute URL. `title` and `description` default to the site's. Every page gets a `<link rel="alternate">` to each feed, so readers find it. Summaries are plain text; items do not carry their full content yet (deviation 42).
- **Other files.** `.text` and `.json` (sorted keys, so output is stable) cover files such as `humans.txt` or a search index; `GeneratedFile(_:contents:)` takes raw bytes. Each closure gets the `Site`, like `routes(in:)`.
- **Content-Type from the extension.** Paths must end in `.txt`, `.xml` or `.json`, so a static host and `SiteServer` send the same type.
- **Checked like pages.** The build fails on a path it writes itself (`robots.txt`, `sitemap*.xml`, `_skerry/`, `_routes.json`), a duplicate path, a file where a built route needs a directory, a feed item linking to a prerendered route no page builds, an empty feed, an untitled or repeated item, and a file containing the value of a `Secret`.

*Tests:* `GeneratedFileTests`.

## Files at fixed paths

`Public/` files get hashed `/_skerry/` URLs. Files that other systems fetch by a path they already know, such as `/.well-known/apple-app-site-association`, `ads.txt`, a search console's verification file or a PDF other sites link to, are also listed in `Site(fixedFiles:)` with the path they are served at:

```swift
Site(..., assets: PublicAsset.all, fixedFiles: [
    // Public/well-known/apple-app-site-association; dot folders in Public/ get no symbol.
    .at("/.well-known/apple-app-site-association", .wellKnownAppleAppSiteAssociation, contentType: "application/json"),
    .at("/ads.txt", .adsTxt),                 // Content-Type from the extension
    .at("/press-kit.pdf", .pressKitPdf),
])
```

- **The path is written out.** It is part of the site's public contract, so it is not derived from where the file sits in `Public/`. It may use only letters, digits, `-`, `.`, `_`, `~` and `/`, so it needs no percent-encoding, and no segment may start with a dot except a leading `/.well-known/` (RFC 8615).
- **Revalidated, not immutable.** The server and `_headers` send `Cache-Control: public, max-age=0, must-revalidate`, the given `Content-Type`, and the page security headers. The server's `ETag` is the content hash. The file's hashed `/_skerry/` copy is still written and served.
- **Precedence.** The server answers a fixed file before any route or redirect.
- **Build errors:**
  - the same path declared twice;
  - a path under `/_skerry/`;
  - a path that a redirect or route history entry matches, since Cloudflare Pages follows a redirect even when a file exists;
  - a path that would replace another output file (`robots.txt`, a page's `index.html`, `_headers`), is a folder the build writes into, or sits inside a file the build writes.
- **Hosts.** `.metaFallback` hosts such as GitHub Pages get no `_headers`, so they pick the content type themselves; GitHub Pages serves an extensionless `apple-app-site-association` as `application/octet-stream`. `/.well-known/` only takes effect at the origin's root.

*Tests:* `FixedFileTests` covers the server's answer (headers, 304, HEAD), the written files and `_headers` rules, the prebuilt server, removal from the next build, and each build error; `StaticSitePreviewTests.servesWellKnownFilesWithTheirRuleContentType` covers the preview serving `/.well-known/` with the rule's `Content-Type`.

## Breadcrumbs

Breadcrumbs come from the route hierarchy and the pages' own titles, never from title-casing URL slugs.

```swift
// A page opts in; the trail renders where Breadcrumbs() is placed and goes into JSON-LD.
var meta: PageMeta {
    PageMeta(title: guide.title, description: guide.summary).breadcrumbs()
}
var content: some HTML {
    Breadcrumbs()                        // <nav aria-label="Breadcrumb"><ol class="breadcrumbs">…
    Article { Heading(guide.title) … }
}

// An ancestor can give itself a shorter name in trails.
PageMeta(title: "Everything about guides", description: "…").breadcrumbTitle("Guides")

// The default parent is the nearest shorter path that is a route; override where the URL
// does not show the hierarchy.
extension Route {
    public var parent: Route? {
        switch self {
        case .post: .blog                // /posts/hello/ belongs under /blog/
        default: pathParent
        }
    }
}
```

- **Hierarchy.** `Routable.parent` defaults to `pathParent`. For `/docs/guides/install/` that tries `/docs/guides/`, then `/docs/`, then `/`, and takes the first that parses as a route. `ancestors` follows `parent` to the root, and stops at a cycle or after 32 levels.
- **Names.** Each ancestor's name is its page's `breadcrumbTitle`, or else its `title`, so the renderer loads each ancestor's page to read its meta. In a static build each ancestor is loaded once and shared by every page below it, even while pages render in parallel. On the server, ancestors load on each request. An on-demand ancestor loads with an empty request.
- **Missing ancestors.** An ancestor whose page throws `PageError.notFound` or redirects is left out of the trail. Other errors fail the render, as the page's own errors would.
- **Markup.** The trail is a `Nav` landmark (`aria-label="Breadcrumb"`, configurable) holding an ordered list of links. The current page is the last link, with `aria-current="page"`. The ancestor links are recorded like `Link`s, so the link check covers them. The root page, and a page that has not opted in, render nothing, which lets a layout include `Breadcrumbs()` on every page.
- **JSON-LD.** The page's `WebPage` gets `breadcrumb`, pointing at a `BreadcrumbList` whose `ListItem`s each have a `position`, `name` and absolute `item`. `SchemaOrgValidator` now knows `BreadcrumbList` and checks Google's rules: every item has a name and a position counting from 1, and every item but the last has an `item` URL.
- **The sample.** Post pages show `Home › post title`. `/posts/` is not a route, so the parent is `/`, and the home page names itself "Home" with `breadcrumbTitle`.

*Tests:*
- `BreadcrumbTests` uses a docs-shaped route tree to cover:
  - default and custom parents, and the cycle guard;
  - the rendered trail, including escaping and short titles;
  - a validated `BreadcrumbList`;
  - a missing ancestor left out;
  - nothing rendered without the opt-in or on the root;
  - one load per ancestor in a static build.
- The sample's post snapshots and its JSON-LD type list now include the trail.

## Structured data, titles and meta tags

`PageKind` stays the main JSON-LD API. `PageMeta(extraSchema:)` adds nodes to the page's one `@graph`, for what `PageKind` does not cover:

```swift
PageMeta(
    title: "skerry: HTML-first websites in Swift",
    description: "…",
    extraSchema: [
        SoftwareSourceCode(name: "skerry", codeRepository: "https://github.com/…",
                           programmingLanguage: "Swift", runtimePlatform: "Swift 6.4",
                           targetProduct: .node("app")),       // links to the node below by @id
        SoftwareApplication(id: "app", name: "skerry", applicationCategory: "DeveloperApplication",
                            operatingSystem: "macOS, Linux", offer: .free),
        FAQPage(faqs.map { Question($0.question, answer: $0.answer) }),
    ]
)
.exactTitle()                     // <title> without the site's template
.meta(.themeColor("#0f0e13", media: "(prefers-color-scheme: dark)"))
```

- **Nodes.** `SoftwareSourceCode`, `SoftwareApplication` (with `Offer` and the existing `AggregateRating`) and `FAQPage` with `Question` and `Answer`. Each node has an `id` fragment (`software`, `app`, `faq` by default), so its `@id` is `<page URL>#software`. Nodes refer to each other and to the framework's nodes with `SchemaReference` (`.publisher`, `.website`, `.webPage`, `.node("app")`), never by spelling an `@id`. `SchemaNode` is a public protocol, so the generated `Schema.*` types can conform when they land.
- **One graph.** The build fails on a second `application/ld+json` block, such as one added with `RawHTML(unsafe:)`, with a message pointing to `extraSchema:`. It also fails on two nodes with one `@id`, and on a reference that does not resolve. These are the same rules `SchemaOrgValidator` applies, so a page that builds also validates.
- **Validator.** `SchemaOrgValidator` knows the new types. It checks that every `FAQPage` `mainEntity` is a `Question` with a `name` and an `acceptedAnswer`, that every `Answer` has `text`, and that every `Offer` has a `price` and a `priceCurrency`. It warns when a `SoftwareApplication` lacks the offer and rating that Google's software-app rich result needs. `codeRepository` and `downloadUrl` must be absolute URLs. Google shows FAQ rich results only for well-known government and health sites, but the markup is valid everywhere.
- **Title templates.** `Site(titleTemplate: "%s | Example")` sets how a page title becomes `<title>`. It defaults to `%s · <site name>`, as before. A page whose title is the site's name, or that calls `.exactTitle()`, is used as it is. `og:title` always carries the bare title.
- **Custom meta tags.** `Site(meta:)` adds `<meta>` tags to every page and `PageMeta.meta(_:)` to one page, replacing a site tag with the same name and `media`: `.themeColor(_:media:)`, `.name(_:content:media:)` and `.property(_:content:)`. Tags the framework writes (`description`, `viewport`, `robots`, `referrer`, `twitter:card`, the Open Graph basics and `article:*` times) fail the build with the API to use instead, and `http-equiv` is not offered, since the security headers own it.

*Tests:* `ExtraSchemaTests` (the nodes validate in one graph, with escaping; status pages; clashing and dangling `@id`s; a second block fails `StaticBuilder` and `checkEveryRoute` with the same message, while the validator still reports it; validator rules for FAQ, offers and repositories; title templates; meta tags, including replacement and refusal).

## Layout primitives

`Stack`, `Spacer`, `Grid`, `Overlay`, `ScrollView` and the `.frame`, `.padding`, `.safeAreaPadding` and `.collapse(below:)` modifiers, as DESIGN.md's Layout primitives section lists them. They render plain flexbox and grid:

```swift
Stack(.horizontal, alignment: .center, spacing: 16) {   // display:flex; gap:16px; align-items:center
    Link(to: .home) { "skerry" }
    Spacer()                                            // flex-grow:1
    Nav(label: "Main") { … }
}
.collapse(below: .rem(30))       // a column when its container is under 30rem (a container query)
.frame(maxWidth: .rem(72))       // a centered column at most 72rem wide
.safeAreaPadding(.horizontal, 20)

Grid(columns: .adaptive(minimum: .rem(18)), spacing: 24) { for card in cards { Article { … } } }
Grid(columns: [.fixed(120), .flexible()]) { … }
Overlay(alignment: .bottomLeading) { Img(…); p { caption } }
ScrollView(.horizontal, spacing: 16, snap: .start, label: "Screenshots") { … }
p { … }.padding(.leading, 8)     // padding-inline-start, so right-to-left pages flip
```

- **Classes, never `style`.** Each primitive puts classes on its element (`sk-hstack sk-gap-16px`) and records the rules behind them while the page renders. The page then links one generated stylesheet holding exactly those rules, at `/_skerry/layout.<hash>.css` with an SRI `integrity`, and the rules sit in `@layer skerry.layout` so the site's own CSS always wins. The file is named by its content, so every page that uses the same primitives shares one cached file. The static build writes each file once and counts it in the route's CSS weight, and `SiteServer` serves the files for pages it renders. A page without primitives links nothing.
- **Inline styles fail the build.** The CSP is `style-src 'self'` with no `'unsafe-inline'` and no style hashes, so browsers drop every `style` attribute and `<style>` element. The build scans each rendered page and fails on either, from `.attributes(.style(…))` or from `RawHTML(unsafe:)`, naming the element and pointing to a `Public/` stylesheet or a primitive. Text that merely contains `style="` is escaped, so it is never flagged.
- **Modifiers** work on any element that takes attributes, including `Section`, `Article`, `Aside`, `Nav`, `Link` and `ExternalLink`, and chain with `.attributes(…)`.
- **Sizes.** Integer literals are CSS pixels, like SwiftUI's points. `.rem`, `.em`, `.ch` and `.percent` are there for sizes that should follow the reader's font size. `.padding()` defaults to `1rem`.
- **Reflow at 320 px.** A full check needs a browser, because text wrapping, images and hand-written CSS decide the width (see deviation 20). The build gives a partial check without one: it warns when a primitive declares a fixed width over 320 px, from `.frame(width:)`, `.frame(minWidth:)`, or `Grid` columns whose fixed tracks and gaps add up to more. `.adaptive` columns use `minmax(min(<minimum>, 100%), 1fr)`, so they always fit.

*Tests:* `LayoutTests` (the classes and exact rules of every primitive, rule order, the hashed and linked stylesheet with its integrity checked against CryptoKit, no link without primitives, one shared file, the build writing and counting it, the server serving it, reflow warnings, and inline styles from attributes, `RawHTML` and `<style>` failing the build while escaped text passes); `ElementNestingTests` (below). The landing page from the friction report was ported to the primitives in a local copy. Its stylesheet lost the hand-written container, grid, flex and breakpoint rules (207 lines to 199; the rest is visual styling), and in a browser it has no horizontal scroll at 320 px.

## Element nesting

`li` requires `Sendable` content, and `ExternalLink` was not `Sendable`, so `li { ExternalLink(url) { "GitHub" } }` did not compile. `ExternalLink`, `Heading`, `Section`, `Article`, `Aside`, `Nav`, `GetForm` and every layout primitive are now `Sendable` when their content is, as `Link` already was. `Section`, `Article`, `Aside` and `Nav` also expose their tag type, so `.attributes(…)` and the layout modifiers work on them.

*Tests:* `ElementNestingTests` puts every exported element and component inside `li`, `p`, `Section`, `Article`, `Aside` and `Nav` and renders the result. The file only compiles while all of them stay `Sendable`. A second test names each wrapper type in a `Sendable` requirement.

## Images and fonts (phase 2)

Images and fonts live in an `Assets/` folder in the site target, next to `Public/`. The target declares `resources: [.copy("Assets")]` and depends on the `SkerryAssets` product; the build plugin turns each file into a typed symbol, and fails with a message naming the product when the dependency is missing. Sites without assets don't import `SkerryAssets`, so they don't compile it.

```swift
// Assets/harbour.jpg         → ImageAsset.harbour        (2400×1350, from the file header)
// Assets/Fonts/Brand.woff2   → FontFile.fontsBrand        (metrics from the font's tables)

Image(.harbour, alt: "The harbour at dawn", priority: true)   // the hero: eager, fetchpriority="high"
Image(.field, alt: "A field", sizes: "(min-width: 42rem) 40rem, 100vw")  // lazy, sizes="auto, …"
Image(decorative: .divider)                                   // alt="", left out of the sitemap

extension FontFamily {
    static let brand = FontFamily(
        provider: .local([.file(.fontsBrandRegular), .file(.fontsBrandBold)]),
        name: "Brand", fallbacks: [.serif]
    )
}
var site = Site(...)
site.fonts = [.brand]
site.imageEncoder = .libvips          // from SkerryImages, in the skerry-images package
struct PostPage: PrerenderedPage, UsesFonts {
    static let fonts: [FontUse] = [.brand.preload(weights: [400])]
}
```

**What `Image` writes.** A `<picture>` with an AVIF and a WebP `<source>` and an `<img>` fallback, each with a `srcset`:

- **Fallback format:** JPEG, or PNG when the source is a PNG, a GIF or a WebP with transparency.
- **Size:** the `<img>` gets the intrinsic `width` and `height`, so nothing shifts while it loads.
- **Widths:** each of 640, 960, 1280, 1920 and 2560 pixels that is below the image's own width, plus its own width, capped at 2560. `widths:` overrides the list.
- **Hero** (`priority: true`): no `loading`, `fetchpriority="high"`, `sizes="100vw"` unless given.
- **Others:** `loading="lazy"`, `decoding="async"` and `sizes="auto, 100vw"`. Browsers that support `auto` size the image from its layout; the others read `100vw`.
- **`src`:** the largest fallback at or below 1280 pixels, for browsers without `srcset`.

**Variant names.** `/_skerry/images/harbour-1280.6a4a6e9ff7.avif`. The hash covers the source's content hash, the width, the format, the quality and the AVIF effort, but not the encoder or its version. The same source and settings give the same URL on every machine, so the HTML does not depend on which libvips encoded it. Changing any setting changes the URL, so CDNs never serve stale bytes. `site.images = ImageSettings(...)` sets formats, widths, quality (AVIF 50, WebP 75, JPEG 75 by default) and AVIF effort.

**AVIF effort by build.** By default the effort is 0 in debug builds and on the development stage (`serve`), and 4 in release builds for staging and production. On the benchmark below, effort 0 encodes about 7× faster for AVIF files about 20% larger. `ImageSettings(avifEffort:)` fixes it for a site, and the `SKERRY_AVIF_EFFORT` environment variable overrides both. The effort is part of every AVIF variant's name, so a debug and a release build never share cached files or URLs, and a debug build's HTML names different AVIF files than a release build's.

**Where encoding happens.** The build plugin only reads headers (JPEG with EXIF orientation, PNG, WebP, GIF) and writes symbols, in Swift, so it needs no image library. The site's `build` step encodes:

1. It collects every variant the rendered pages reference.
2. It encodes those missing from the cache, one source width per task across all cores. Each task decodes once, with libvips' shrink-on-load, then writes every format. Files land in the cache under temporary names and are renamed into place, so an interrupted build leaves no partial file.
3. It hard-links each variant into `dist/_skerry/images/`, or copies where links fail.

The cache is `.skerry-build/images/<encoder>-<version>/` in the working directory (`build --image-cache <dir>` moves it). It sits outside `dist/`, so deleting the output keeps the encoding work, and CI can cache it separately (see [`Examples/CI/github-actions.yml`](../Examples/CI/github-actions.yml)). A libvips upgrade starts a new folder.

The development server encodes a variant through the same cache the first time the browser asks for it. The production server serves `dist/`. A site that renders `Image` without an encoder fails to build, and the error names the fix.

**libvips binding.** `SkerryImages`, in the `skerry-images` package, calls `vips_thumbnail` (shrink-on-load, EXIF auto-rotation, never enlarging), then `heifsave` with AV1, `webpsave`, `jpegsave` (progressive, optimized Huffman tables, transparency flattened onto white) or `pngsave`, all without metadata. libvips is started once per process, with its own thread pool at one thread per image, because Skerry already runs one image per core, and with its operation cache off. Sites that render no `Image` don't depend on that package. They don't link libvips, compile its module or evaluate its pkg-config, and they don't need it installed: CI builds and tests this package on Linux with no libvips present.

**Fonts.** `site.fonts` writes one stylesheet, `/_skerry/fonts.<hash>.css`, linked from every page before the site's own stylesheets. It has:

- an `@font-face` per file, with `font-display: swap`;
- a fallback face per family: `local("Times New Roman")` for `.serif`, Arial for `.sansSerif` and `.systemUI`, Courier New for `.monospace`. Its `size-adjust` and its ascent, descent and line-gap overrides are computed from the font's metrics;
- `--font-<family-name>` with the whole stack, for example `"Source Serif 4", "Source Serif 4 fallback", serif`.

Font files go to `/_skerry/fonts/<name>.<hash>.woff2`. A page that conforms to `UsesFonts` lists its families in `fonts`, which adds a `<link rel="preload" as="font" type="font/woff2" crossorigin>` for each weight it asks for. The build fails when a page names a family that is not in `site.fonts`, or preloads a weight or style the family has no file for. A variable font's file covers every weight on its `wght` axis.

**Font metrics.** The plugin reads WOFF2 directly:

1. It parses the table directory and decompresses the brotli stream, with Apple's Compression framework on macOS and libbrotli on Linux. libbrotli is loaded with `dlopen` when the first font is read, so sites without fonts need nothing extra.
2. It reads `head`, `hhea`, `OS/2` (the typo metrics when USE_TYPO_METRICS is set), `fvar`, `cmap` and `hmtx`.
3. It computes the average width as the advance of a–z and the space, weighted by English letter frequency.

The fallback fonts' metrics were read with the same code from the macOS copies of Arial, Times New Roman and Courier New, so the ratio compares like with like. Arial's ascent, descent and line gap match the published values (1854, −434, 67 per 2048). Percentages are rounded with integers, so every platform prints the same CSS.

**Budgets and sitemap.** An image on the critical path (`priority: true`) counts toward the route's `images` budget, as its largest variant in the best format, which is what a wide screen in a current browser downloads. Lazy images are reported in the route's lazy-image total. Preloaded font files count as requests. Every non-decorative image on an indexable page adds an `image:image` entry to the sitemap: the largest fallback variant, at most 1,000 per page. The `xmlns:image` namespace appears only when some page has one, so sites without images keep the same sitemap as before.

**The sample site** shows the gate: the home page has the hero (`harbour.jpg`, 2400×1350) and two lazy images, `field.jpg` and `diagram.png`, which gets a PNG fallback. The images are generated noise, so there is nothing to license. Source Serif 4 (SIL Open Font License, licence file next to the fonts) is the body font, preloaded on the home and post pages, with a computed Times New Roman fallback: `size-adjust: 111.78%`, `ascent-override: 92.69%`, `descent-override: 29.97%`.

*Tests:*
- `AssetsGeneratorTests`, `ImageHeaderTests`, `FontMetricsTests`: headers, EXIF rotation, PNG transparency, WebP and GIF, WOFF2 metrics, and generator errors (SVG, TTF, broken files, name clashes, all reported at once).
- `ImageMarkupTests`: hero, lazy and decorative markup, width selection, fallback formats, and a pinned variant name.
- `FontTests`: the stylesheet, percentages, preloads, variable fonts, and build failures for unknown families and missing weights.
- `ImageBuildTests`: encoding, cache reuse, links, budgets, the image sitemap, the plain sitemap without images, the missing-encoder error, an image over budget, and an encoder failure that leaves no partial file.
- `ImageServerTests`: the development server encoding on request, with ETag and 304; the production server.
- `AVIFEffortTests`: effort 0 in debug builds, an explicit setting winning, and the effort changing the variant name.
- `AssetsExtensionTests`: a site that renders `Image` without the extension fails to build with the fix in the message; the properties share one extension.
- `SkerryImagesTests` (in [`skerry-images`](https://github.com/Skerry-swift/skerry-images)), which use libvips:
  - every format at the requested width, with AVIF and WebP smaller than JPEG;
  - plugin dimensions equal to libvips' for every sample image;
  - a corrupt source;
  - the sample site built with libvips, every variant decoded and its width checked;
  - identical HTML from libvips and the placeholder encoder.
- `PackageLayoutTests`: no libvips target or product in this package, and no dependency of the core on `SkerryAssets`.

### Phase 2 gate

The gate (DESIGN.md, Decisions, "Phase 2 gate") has three parts. Results from 2026-10-21:

1. **Images.** The sample's home page renders the hero (`fetchpriority="high"`, eager, `sizes="100vw"`) and two lazy images (`loading="lazy"`, `sizes="auto, …"`). Each is a `<picture>` with AVIF and WebP `srcset`s and a JPEG `srcset` (PNG for `diagram.png`), plus `width` and `height`. A build writes the 36 variants. `SkerryImagesTests` decodes each one with libvips and checks its width. The sitemap lists the three images.
2. **A local font.** Source Serif 4 is preloaded on the home and post pages, through `/_skerry/fonts.<hash>.css`, with a computed Times New Roman fallback (`size-adjust: 111.78%`, `ascent-override: 92.69%`, `descent-override: 29.97%`, `line-gap-override: 0.00%`).
3. **The same HTML on macOS and Linux.** The sample was built on macOS (Homebrew libvips 8.18.7) and in the `swift:6.4` image (Ubuntu 26.04, libvips 8.18.0). All 17 output files other than the image variants and the build index are byte-identical: the 8 HTML pages, both stylesheets, the font files, `sitemap.xml`, `robots.txt`, `_headers` and `_redirects`. The 36 variants have the same names on both. The WebP, JPEG and PNG files are byte-identical too; the 12 AVIF files differ, because the two systems have different AV1 encoder builds. That is why parity is checked on HTML.

**Tests.**

| Platform | `skerry` | `skerry-images` |
| --- | --- | --- |
| macOS (Xcode Swift 6.4) | 219 tests pass: 160 + 35 + 24 | 6 pass |
| Linux, `swift:6.4` image | the same 219 pass, with no libvips installed | 6 pass |

The counts include the landing-page fixes merged from `main` (192 tests before phase 2). GitHub CI runs the core without libvips, the images package with it, and the server package building the sample with real encoding.

**The 5,000-post benchmark with one image per post** ([`../benchmarks/RESULTS-phase2.md`](../benchmarks/RESULTS-phase2.md)). The site has 45,000 variants: 1200 px sources at 640, 960 and 1200 px, in AVIF, WebP and JPEG. All runs were on AC power on an M5 MacBook Air.

| | Cold | Warm |
| --- | --- | --- |
| Compile | 27.0 s, 677 MB peak | no-op 2.3 s |
| Site build | 24.4 min to encode every variant, at about 0.25 CPU-seconds per variant; AVIF at effort 4 is most of it, and effort 0 takes 3.6 min for 20% larger AVIF files | 1.7 s |

A build into an empty `dist/` with the image cache restored takes 9.6 s.

**Compile cost for sites without images.** `Image` and `Font` live in `SkerryAssets`, which such sites don't import, so they don't compile it; libvips is in another package entirely. Measured against `main` (details and caveats in the results file):

- **No-op builds:** unchanged (1.85 s against 1.83 s).
- **Core module:** a release rebuild takes 7.4 CPU-seconds against 7.0 on `main`. Before the move it was 2.3 s more.
- **Cold compile of the benchmark site:** 61.4 CPU-seconds against 59.3 on AC. The wall time was 18.4 s against 17.7 s, measured on battery, the only run where the machine did not freeze.

**Re-run on AC power (2026-10-24)** with [`../scripts/macos-gate.sh`](../scripts/macos-gate.sh), on a machine that did not freeze (Swift 6.4, Homebrew libvips 8.18.7). Parity held again: 17 files byte-identical, 36 variants with the same names, only the 12 AVIF files different. The compile timing (`STEPS=timing`, three interleaved runs per side, medians) was taken twice, once against `main` before phase 2 and once against the phase 2 merge, to split phase 2's cost from what came after it:

| Site without images | Before phase 2 (`4e7f1bb`) | Phase 2 merge (`8acd268`) | `main` after getting started |
| --- | ---: | ---: | ---: |
| No-op build | 1.21 s | 1.27 s | 1.57 s / 1.71 s |
| Cold compile | 15.29 s | 16.46 s | 17.58 s / 18.11 s |
| Peak memory, cold compile | 655 MB | 697 MB | 704 MB / 697 MB |

The last column has one figure per run. Phase 2 on its own costs a site without images about 0.6 s on a cold compile (4%) and 42 MB, and nothing measurable on a no-op build, as above. Getting started (`64d38f9`) costs another 1.65 s cold and 0.44 s on every no-op build (35% over the phase 2 merge). Part of the cold cost was the `Skerry` core's new dependency on `SkerryHTTP` for `dev` and `preview`, so every static site compiled the localhost server, production builds included. The server now lives only in the `skerry` tool (Developer commands, `dev`). Measured directly against `main` on the M5 (2026-10-25), that saves 0.46 s of a cold compile (14.83 to 14.37 s, 3%) and nothing on a no-op build (1.43 s both); in the `swift:6.4` image it saves 4.1 s of 48.2. The rest was bisected the same way (runs D to H): against the phase 2 merge, the fix leaves 0.42 s on every no-op build and about 0.7 s cold, within noise. The no-op cost is the `AstroCommand` command plugin. Declaring it costs every dependent site 0.33–0.40 s per no-op build on macOS (1.42 s against 1.09 s with only the plugin removed), even though a build never runs it. The templates' resource folder, the `skerry` executable and the two libraries cost nothing measurable. The plugin is gone: the commands are `swift run skerry dev|build|preview` (Developer commands). With both fixes, measured against `main` in one run (run J): a cold compile 13.92 s against 15.15 s (−8%), a no-op build 1.24 s against 1.41 s (−0.17 s by the median, −0.27 s by the mean). Details in the results file.

## Indexable media

Images with alt text (`Img`, `Picture`, `Image`) and `Video` are indexable unless `indexable: false`; decorative images never are. An indexable file is also written at a permanent `/media/` address, from its path in `Public/` or `Assets/`, served with revalidation, and listed in the sitemap. `Img`, `Picture` and `Video` use that address on the page. `Image` uses it as `src`, which search engines read, and keeps hashed files in `srcset`. Two files that would take one address fail the build.

`Video` requires a title, description, thumbnail, publication date and captions (or `.noSpeech`). It writes `<video preload="none">`, a `video:video` sitemap entry and a `VideoObject` in JSON-LD. The servers answer one byte range per request. Videos are read into memory to be served, so they suit short clips.

## Forms and actions (phase 3a)

A form is an input type, an error enum and an action. Add the `SkerryActions` product to the site's target; posts need a server, so the site also turns on the `Server` trait and uses `SkerryServer`.

```swift
import SkerryActions

struct SubscribeInput: FormInput {
    var email = ""
    static let fields: [FormField<Self>] = [.email("Email address", name: "email", \.email)]
}

enum SubscribeError: String, FormError {
    case alreadySubscribed
    var message: String { "You're already on the list." }
    var field: String? { "email" }          // marked and focused
}

let subscribe = Action<SubscribeInput, SubscribeError>("subscribe") { input, context in
    guard try await list.add(input.email) else { throw SubscribeError.alreadySubscribed }
    return .redirect(to: Route.thanks)      // 303, so a reload does not post again
}

// In the site:
site.actions = [subscribe]
site.sessionKey = env.sessionKey            // a Secret of 32 characters or more

// In an OnDemandPage:
Form(subscribe, submit: "Subscribe")
Form(subscribe) { form in form.field(\.email); SubmitButton("Subscribe") }   // your own arrangement
```

- **Fields.** `.text`, `.email`, `.password`, `.url`, `.multiline` and `.checkbox`. One list gives the label, the input type and the HTML constraints, and the server checks the same constraints before the action runs. `FormError.error(for:in:)` maps a broken constraint to one of your own cases; without it the form shows a message such as "Email address is required."
- **Errors without JavaScript.** The post answers 303 to the same page with `?error=<code>&form=<action>`. Only codes the form can produce are shown, never text from the URL. What was typed travels in a signed, HttpOnly cookie that lasts five minutes and is shown once; passwords are never in it, and values that would not fit in a cookie are dropped, longest first.
- **With JavaScript.** A script of under 1.1 KB sends the same post with `X-Enhanced: 1` and swaps in the form from the answer, or goes to the page in `X-Location`. The server takes that form from the page it would have shown, so the two cannot differ. If the request fails, the form is sent the ordinary way. The script is the only one the page's CSP allows, by hash. The default JS budget grows by its size; a budget you set yourself for the route is held to, script included.
- **Checks on every post**, in this order: `Origin` and `Sec-Fetch-Site` say the site itself (403); the body is a form (415, 400); the rate limit, 10 posts in 10 minutes per action and address (429); the CSRF token matches the action, page and session and is under 12 hours old; the honeypot is empty; at least 3 seconds passed since the form was made (403). `Protection(minimumFillTime:limit:per:)` adjusts the time and the limit; none can be switched off.
- **Sessions.** `context.session` in an action and in an on-demand page's `load` holds an id and short strings in a signed cookie (`__Host-`, HttpOnly, Secure, SameSite=Lax; without the prefix and Secure in development). Call `rotate()` at sign-in and `signOut()` to end it. The visitor can read the values, and a copied cookie works until it expires, 12 hours by default.
- **Rate limits are per process.** Several instances each count for themselves. Behind a proxy set `site.trustedProxies` to the number of proxies, or every visitor shares one limit; the server logs a warning when it sees `X-Forwarded-For` without it.
- **Caching.** A page with a form is always `no-store`, and has no ETag.

### Phase 3a gate

| Gate | Held by |
| --- | --- |
| The sample's form works without JavaScript and through the enhancer, from one handler, in `dev` and production, through Hummingbird | `SubscribeFormTests.theGate`, over real sockets |
| Cross-site posts, posts without a token, a filled honeypot, a too-fast post and a burst are refused | The same test, and `ActionsTests` |
| The error is announced and its field focused | Markup in both suites; the focus itself was checked by hand in Chromium, with the enhancer and with a native submit (2026-12-22) |
| The enhancer is the only script the CSP allows, and counts toward the JS budget | `ActionsTests` |

No test runs the enhancer's JavaScript, and it has not been tried in Safari or Firefox, or with a screen reader.

## Actions as an API (phase 3b)

Off unless the site sets it. Each action then also answers JSON, with the same handler, validation and rate limit as its form:

```swift
site.actionsAPI = ActionsAPI(keys: ["ios-app": env.appKey])          // or ActionsAPI { token in … }, returning an AccessToken or nil
```

```bash
curl https://example.com/api/subscribe -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' -d '{"email": "ada@example.com"}'
```

- **Answers.** Success is `{"next": "<URL>"}`, with `data` when the handler returned `.redirect(to:returning:)`. Errors are `application/problem+json` with a `code` and `field`: the codes a form uses, such as `alreadySubscribed` or `email.malformed`. An unknown field is an error, not ignored.
- **The credential decides CSRF, nothing else.** A bearer token needs no CSRF token, and cookies sent with it are ignored. A call with the site's cookies needs `X-CSRF-Token` (`ActionToken.current(for:)` in an on-demand page) and passes the origin checks. A wrong bearer token is a 401 and never falls back to the cookie. `context.auth` tells the handler which it was.
- **Who may call.** `Action(…, api: .bearer)` is the default; `.anonymous` also takes calls without a credential, limited per address, and `.none` leaves the action out. The honeypot and fill time apply only where a form was made for a visitor.
- **`/api/openapi.json`** is an OpenAPI 3.1 description made from the fields and error enums. It is public once the API is on.

## Caching on-demand pages (phase 3b)

```swift
enum Tag: CacheTag { case product(String), catalog }

// In an on-demand page's load:
context.cache.set(maxAge: .minutes(5), staleWhileRevalidate: .hours(1), tags: [Tag.product(id), Tag.catalog])

// In an action, once the change is saved:
try await context.cache.invalidate(Tag.product(id))
```

- `site.cacheRules = { route in … }` sets it by route; a page's own `set` wins. Elsewhere, such as in a job, use `SiteServer.cache`.
- **No visitor's page reaches another.** A page that reads the request in `load` or while rendering (a header, a cookie, the session, the address, the raw query), sets a cookie or holds a form is never stored, whatever it asks for, and the server logs why. There is no way to override this.
- One copy per route: parameters the route does not have, such as `utm_source`, share it. Cached responses carry `Cache-Status: skerry; hit`, and keep their ETag and security headers.
- A page that was rendering while a tag was invalidated is not stored, since it may have read the old data. After `maxAge`, one request renders the replacement while others get the old page.
- Development renders every time and logs what it would have kept.
- The cache is 64 MB of this process's memory, least recently used first out. **With several servers, each has its own**, and invalidating on one does not reach the others: set `site.cacheProvider` to a shared `RouteCacheProvider`.

## Databases (phase 3b)

Turn on the `Database` trait and add the `SkerryDatabase` product. It is not an ORM: you write SQL.

```swift
import SkerryDatabase

site.database = Database(url: env.databaseURL, migrations: [
    Migration("0001-orders", "CREATE TABLE orders (id TEXT PRIMARY KEY, customer TEXT NOT NULL, placed_at TIMESTAMP NOT NULL)"),
])

let orders = try await context.db.query("SELECT id, placed_at FROM orders WHERE customer = \(id)", as: Order.self)
try await context.db.transaction { … }                     // queries inside join it; a throw undoes them
```

- **Interpolated values are parameters**, sent apart from the SQL. `\(list: ids)` is for `IN (…)`; `\(unsafe: text)` is the only way to write text into the statement.
- **Rows** decode into flat `Codable` types by column name, `placed_at` to `placedAt`. A nested struct or array is read from a JSON column.
- **URLs.** `postgres://user:password@host/name` or `sqlite:path`. Without one, development uses `.skerry/development.sqlite` and production refuses to start. Postgres uses TLS and checks the certificate, except to this machine; add `?sslmode=disable` on a private network without it.
- **Migrations** run by themselves in development. Elsewhere run `<site> db migrate` when you deploy (`db status` lists what is waiting); until then queries fail and say so. Each runs once, in a transaction, under a lock, and an edited one is refused. Write one statement per string.
- **Errors** are `DatabaseError`, with a `kind` such as `.uniqueViolation`, and never repeat the query's values.
- **Tests.** `Database.temporary(migrations:)` is a new SQLite database in memory; `Database.withTemporaryPostgres(on:)` makes a Postgres one and drops it.
- `context.db` also works in a prerendered page's `load`, so a static build can read a database.

### Phase 3b gate

| Gate | Held by |
| --- | --- |
| A JSON call and a form post reach one handler with the same checks | `GateTests`, `ActionsAPITests`, and `SubscribeFormTests.theAPIAndTheCache` through Hummingbird |
| A bearer call skips CSRF and a cookie call does not | `GateTests`, `ActionsAPITests` |
| An on-demand page reads a database and is invalidated by tag | `GateTests`, on SQLite and, in CI's `linux-database` job, on Postgres |

## Middleware and sign-in rules (phase 3c)

Skerry has no accounts of its own. Middleware turns a request into your own values, and a requirement says who may go where:

```swift
enum UserKey: ContextKey { typealias Value = User }
extension VisitorContext { var user: User? { values[UserKey.self] } }

extension Requirement {
    static let signedIn = Requirement("signed in") { $0.user != nil }
    static let admin = Requirement("an admin", otherwise: .forbidden) { $0.user?.isAdmin == true }
}

site.middleware = [{ context in
    guard let id = context.session?["user"] else { return }
    context.values[UserKey.self] = try await users.find(id)
}]
site.requirements = { route in
    switch route {
    case .account: [.signedIn]
    default: []
    }
}
site.signIn = { _ in .signIn }                                              // instead of a plain 401

let rename = Action<RenameInput, RenameError>("rename", requires: [.signedIn]) { input, context in … }
```

- **Put `requires:` on every action that needs it.** `site.requirements` covers a route's page and the forms posted to it, but a JSON call has no route, so only the action's own rule stops it.
- **Middleware runs** before on-demand pages, form posts and JSON calls, and before the page cache. It can set values or throw a `PageError`: `.redirect`, `.unauthorized` (401, or the sign-in page), `.forbidden` (403) or `.notFound`. It never runs for prerendered pages, files or addresses no route owns. It runs a second time when the form enhancer gets a form back with an error, since the page is rendered again.
- **A prerendered route with a requirement fails the build**, since everyone would get the file. Values are not available to a `PrerenderedPage` at all: the compiler refuses.
- **Caching.** A page that reads a value is never stored for others. One that only has a requirement may be, since the rule is checked before the cache, but it is always sent as `private`. If middleware itself refuses visitors by throwing, Skerry cannot know that, so don't give those pages a public cache policy; use a requirement.
- **Bearer calls.** `context.accessToken` says whose token it is, and `context.session` is nil in middleware whatever cookies came along.
- Breadcrumbs leave out pages the visitor may not open.
- **Signing in and out:** call `context.session.rotate()` and set your user's id, or `context.session.signOut()`. A session is a signed cookie, so a stolen copy works until it expires: check anything you can revoke in middleware. For a form that is only a button, use `Action<NoInput, NoFailure>`.

## File uploads (phase 3c)

```swift
struct PhotoInput: FormInput {
    var photo: UploadedFile?

    static let fields: [FormField<Self>] = [
        .file("Photo", name: "photo", \.photo, types: [.jpeg, .png], maxSize: .mb(5)),
    ]
}

let setPhoto = Action<PhotoInput, NoFailure>("set-photo", requires: [.signedIn]) { input, context in
    try input.photo?.move(to: photos.appending(path: UUID().uuidString))
    return .redirect(to: Route.account)
}
```

- **Files go to disk as they arrive**, each up to its field's limit. The rest is read and dropped so that the form can explain, and the server hangs up 100 MB past the limits. Nothing is written before the form's token and the action's requirements are checked, and one address can start 30 uploads in 10 minutes.
- **The temporary file is deleted when the action ends**, so move it or read it. With several servers, move it to storage they share.
- **Types are recognised by the file's first bytes**, not by what the browser says. There is no type for SVG or HTML, which can run scripts as your site; write your own `FileType` only if you serve them from another domain. `filename` is for showing, never for a path.
- **Errors** are `photo.missing`, `photo.tooLarge` and `photo.wrongType`, or your own through `FormError.error(for:in:)`. The form says what it accepts, and a script of 171 bytes warns about size when the file is chosen. After an error the visitor has to choose the file again; browsers allow nothing else.
- One file per field, and forms only: an action with a file field is not in the JSON API.
- A proxy in front of the server has its own body limit, often 1 MB; raise it to match.

### Phase 3c gate

| Gate | Held by |
| --- | --- |
| A signed-out visitor is refused on a page, a form and a JSON call by one rule | `MiddlewareTests`, and `SubscribeFormTests.theAccount` through Hummingbird |
| Signing out clears the session | `theAccount`, `ActionsTests` |
| An upload over its limit is refused without filling memory | `UploadTests`: 60 MB against a 100 KB limit, with under 1 KB held between chunks; `theAccount` |

## Following a save (phase 4a)

Phase 4 starts with the dev loop, because content collections will use the same path: read the change, skip the compiler, tell the browser.

| Saved | What `skerry dev` does | Static site | With `SkerryServer` |
| --- | --- | --- | --- |
| A stylesheet in `Public/` | Runs the site again, swaps the stylesheet; the page stays loaded | 0.1–0.4 s | 0.1–0.4 s |
| A file in `Content/`, also a new or deleted one (phase 4b) | Runs the site again, reloads the page | 0.1–0.5 s | not timed |
| Another file in `Public/` | Runs the site again, reloads the page | 0.3 s | not timed |
| Swift, `routes.manifest`, `Assets/`, or a file added to or removed from `Public/` | Compiles, runs the site again, reloads the page | 2.9–3.0 s | 5.8–6.3 s, once 12.4 s |

Times are from the save to the browser being told, on an M5 with the landing template, three saves of each kind (2026-12-23). The `Content/` row is the blog template, on battery power.

- **Skipping the compiler.** The plugin compiles each file's hash into its `PublicAsset` symbol. Under `dev`, the tool passes the site its targets' folders (`SKERRY_DEV_SOURCES`), and a symbol whose source file differs from the compiled copy takes its contents and hash from the source. Adding or removing a file changes which symbols exist, so that still compiles.
- **Telling the browser.** The tool serves an event stream on the next port up (4322), or any free port when that one is taken. Pages get a script that listens to it.
- **The script is never in a build.** The servers add it to pages as they send them, allow it by hash in that response's Content-Security-Policy, and send those pages `no-store`. `.build/skerry-dev/`, `skerry build` and `skerry preview` don't have it, so use `preview` to check real headers.
- **After an error**, open pages stay as they were until a save succeeds. If the error was in Swift, the next save compiles whatever it touches.
- *Not done:* an error overlay in the page. Files in `Public/` of a target in another package are not watched, as before.

## Content collections (phase 4b)

Markdown files with typed frontmatter. `skerry new my-blog --template blog` writes a site that uses them, with tags, drafts, an Atom feed and an about page in Markdown. In a site of your own, turn on the `Content` trait, depend on the `SkerryContent` product, put the files in the target's `Content/` folder and add `.copy("Content")` to its `resources`:

```swift
struct Post: Decodable, Sendable {
    let title: String
    let date: Date
    var tags: [String]?
}

let posts = Collection<Post>(loader: .files("posts/*.md", in: .module))
```

An entry's `id` is its path without the extension, so `Content/posts/hello-world.md` is `hello-world`. `"docs/**/*.md"` includes the folders inside, and those ids hold slashes. In a page:

```swift
static func routes(in site: Site<Route>) async throws -> [Route] {
    try await posts.entries().map { .post(slug: $0.id) }
}

static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> PostPage {
    guard case .post(let slug) = route else { throw PageError.notFound }
    return PostPage(post: try await posts.entry(slug))   // no such post: PageError.notFound
}
```

`post.title` reads the frontmatter, `post.body` is the Markdown, placed in `content` like any element, and `post.body.headings` lists the headings with their ids for a table of contents. Entries come in id order, so sort them by what the frontmatter holds.

**A mistake fails the build and names the file and line.** All the files' mistakes are reported together:

```text
Content/posts/hello.md:3:7: error: `date` is "soon", but it must be a date like 2026-10-14, or a time like 2026-10-14T09:30:00Z
Content/posts/other.md:2:1: error: `summary` is missing, and Post needs it; is `sumary` a misspelling of it?
```

A key the schema does not have is an error too, since a misspelled optional key would otherwise do nothing. Under `skerry dev` the paths start at the package.

**The Markdown** is CommonMark with GitHub's tables, strikethrough, task lists and bare links. It follows the rules of the rest of a page:

- *Headings* take their level from where the Markdown is placed, so `##` under the page's own heading is one level below it, and levels never skip. Each gets an `id` from its text.
- *Links* starting with `/` are checked against the site's routes and files, `#` against the headings, including on other pages. Others must be `https:`, `http:` or `mailto:`.
- *Raw HTML* is an error; comments are left out. *Images* need a description, and `site.markdownImage` says what one becomes, for example an `Image` from `Assets/`. Without it an image is an error.
- *Text that is not in a file*, such as a row from a database, renders with `try Markdown(text)`, under the same rules. Nesting deeper than 100 levels is refused.

Files are read once per process: by each build, and by a server when it starts. A server shows new content after it is deployed again.

**Colors in code.** A fenced block that names its language gets `<span>`s with the classes `tok-keyword`, `tok-type`, `tok-string`, `tok-comment`, `tok-number` and `tok-property` while the page is built, for the stylesheet to color. It knows Swift, shell, JSON, YAML, HTML, XML, CSS and SQL, and leaves other languages as they are. `HighlightedCode("let a = 1", language: "swift")` does the same for code in a page's Swift. The `<pre>` has `tabindex="0"`, so the keyboard can scroll a long line. See deviation 48.

*Not done:* `Paginated`, `.http` and `.custom` loaders, reusing pages whose entry did not change, webhooks, and full content in feeds.

*Tests:* `SkerryContentTests`, which need the trait: `swift test --traits Content`.

## Live updates (phase 4c)

A part of an on-demand page that follows its data while the page is open, with the same tags that drop cached pages:

```swift
import SkerryLive

site.live = LiveUpdates()

// In an on-demand page's content:
Live(Tag.comments(post.id)) {
    ul { for comment in comments { CommentRow(comment) } }
}

// In an action, once the change is saved, as for the cache:
try await context.cache.invalidate(Tag.comments(post.id))
```

The page is whole without JavaScript, and a reload shows the same thing. With it, a script of 1.3 KB (0.7 KB compressed) listens to the page's stream (server-sent events, at `/_skerry/live` + the page's path) and swaps in what changed. There is no second template and nothing else to publish: when a tag is invalidated the server renders the page again and sends the `Live` parts that differ.

- **Every update is a request of that visitor's.** Middleware, `requirements` and `load` run again with the headers the stream was opened with. A visitor who lost access gets no more updates. Visitors share one rendering when the page reads nothing from the request; a page that does is rendered for each of them, so keep its `load` quick.
- **Nothing is missed.** A stream starts with the parts as they are now, and the browser leaves alone what it already shows. That covers a page from the cache, a lost connection and a restarted server.
- **Only a page someone sees listens.** Hidden tabs, pages in the back/forward cache and speculatively loaded ones hold no connection, and catch up when shown.
- Updates replace the part's whole content. Focus returns to an element with an `id` or a link; text being typed and an open `details` would be lost, so a form inside `Live` is a build problem. `Live(…, announced: true)` has screen readers read the new content out, for short things such as a status.
- HTML goes in with `setHTML()`, which drops scripts and event handlers, or `innerHTML` in browsers without it. The content is escaped like any page and the CSP is unchanged.
- A burst of changes becomes one update, at most ten a second per page. A quiet stream gets a line every 20 s so that proxies keep it open.
- `LiveUpdates(maxConnections: 1_000)` is the limit for the process. A page above it still works, without updates, and asks again after 30 s. Allow the server enough open files (`ulimit -n`) for the limit you set.
- `Live` on a prerendered page, inside another `Live`, or without `site.live` is a build problem too.

**With several servers**, invalidating on one does not reach pages connected to another, also with a shared `RouteCacheProvider`. Those pages are current when they connect, not after.

1,000 pages listening to a release build on an M5 (AC power) all had a change within 35 ms of the request that made it, and 103 ms the first time; the process grew from 13 to 87 MB.

*Not done:* live parts on prerendered pages, updates across servers, sending only the changed rows of a list, and typed WebSockets.

*Tests:* `LiveTests`, and in `SkerryServerTests` a stream over a real socket, including that a stopping server does not wait for it and that a closed page gives its place back. In a browser (Chrome 156), checked by hand: classes, ids and `data-` attributes survive `setHTML()`, new layout styles load before the content that needs them, focus stays, injected scripts do not run, and hidden and cached pages catch up.

## Decisions from phase 1 (2026-10-16)

DESIGN.md records eight decisions on the questions this package raised. Here is what was built for each, and the test that holds it.

1. **Route table: option (a), a manifest the build plugin turns into code.** Both options were prototyped:
   - (a) `routes.manifest`, compiled by `SkerryCodegenCore.RouteManifest`, is what the sample uses;
   - (b) a Swift value pairing each case with its shape lives in `Tests/SkerryCodegenTests/RouteTableValuePrototype.swift`.

   Option (b) is clean in one direction, because enum cases are functions (`Route.post` is `(String) -> Route`). Going back from a value to its URL, though, needs to destructure a case, which Swift cannot do generically without macros. The prototype has to use `Mirror`: case names are matched as strings at runtime (its test shows that a misspelled name compiles), and reflection is unavailable in Embedded Swift, which the shared module must support for islands in phase 5. Option (a) generates a plain `switch` and `if` chain for both directions, with no reflection. It works in Embedded Swift, checks shadowed or duplicate shapes at the manifest line, and lets the plugin know the enum's name (which decision 2 needs).

   The costs of (a): the case list lives outside Swift, so jump-to-definition lands in generated code, and parameter types are limited to `String`, `Int` and their optionals. History and other members stay in Swift extensions. `checkEveryRoute` still tests the round trip for every reachable route.

   *Tests:* `RouteManifestTests` covers parsing, generated source, generated code type-checking with a round trip, and eight kinds of bad manifest; the sample tests cover the generated `Route`.
2. **Typealiases are generated.** The plugin writes `SiteTypes.swift` (`Link`, `PageMeta`) into a target that depends on Skerry when the target or one of its dependencies has a `routes.manifest` whose enum is named `Route`, importing that module. A site with another name, or a hand-written route enum, writes the two lines itself. The sample's hand-written file is gone. *Tests:* `TypealiasTests`; the sample compiles only with the generated file.
3. **Per-page `Anchors`.** `Page` has `associatedtype Anchors: PageAnchor = NoAnchors`; `enum Anchors: String, PageAnchor` lists a page's heading ids, and a case can return `aliases`. `Heading(…, id: Anchors.x)` and `Link(to:fragment: PostPage.Anchors.x)` take them. The build checks that the link's route resolves (through `Site.page`) to the page type whose `Anchors` it named, and that the rendered page has the id. Duplicate ids are rejected. Site-wide `Fragment` symbols remain for shared anchors. *Tests:* `PageAnchorTests` (own anchor, another page's anchor, declared but not rendered, alias, `checkEveryRoute`) and the sample's link to `PostPage.Anchors.discuss`.
4. **`PrerenderedPage` and `OnDemandPage`.**
   - A prerendered `load` gets a `PrerenderContext` (site and route only), so `context.request` and `context.isPrefetch` do not compile.
   - An on-demand `load` gets a `RequestContext` with a non-optional `request`. `sitemapRoutes(in:)` lets on-demand routes opt into the sitemap.
   - The page kind is also the route's rendering mode; nothing else declares it (deviation 4).

   *Tests:* `CompileTimeTests` type-checks snippets with the toolchain that built the tests. It shows that `context.request` and `context.isPrefetch` fail in a prerendered page and compile in an on-demand one, and that `HTMLRaw` and `b` are not in scope. `PageKindTests` shows the page kind deciding the mode.
5. **`import Elementary` fails the build.** The plugin's tool scans every Swift file of each target that uses the plugin. It catches any access level, attribute, or scoped import such as `import struct Elementary.HTMLRaw`. The build fails at the import line unless the file is listed in the target's `EscapeHatches.txt` as `Path/File.swift: reason`. An entry without a reason is an error, and an entry for a file that no longer imports Elementary is a warning. Verified end to end: adding `import Elementary` to `Examples/SampleSiteKit` makes `swift build` fail with that message. *Tests:* `ImportCheckTests`, including runs of the real `SkerryCodegen` binary that exit 1 on a bad import and 0 for an allowlisted one.
6. **Production serves `dist/`.**
   - `SiteServer(site:prebuilt:)` serves prerendered routes, hashed assets, `robots.txt`, the sitemap and `404.html` from the built directory, and renders only on-demand routes.
   - ETags and `Last-Modified` come from the page index the build writes into `.skerry-build`. The server refuses to start without a build.
   - `SiteServer(site:)`, the development server, still renders every route per request. `serve` picks production when `SKERRY_STAGE=production`.

   *Tests:* `PrebuiltServerTests` (it edits a built file and sees the edit served) and the sample's production server test.
7. **Brotli budgets: the `brotli` binary, with fallbacks.** Measurement uses the first of these that is available, and the report names the method (`BuildReport.compression`):
   1. by default, an in-process estimate inside each page's render task (Apple brotli level 2, or zlib on Linux), labelled as an estimate. With `Budgets(measurement: .exact)`, the `brotli` command-line tool at `-q 11`, which matches how static hosts precompress;
   2. Apple's Compression framework brotli, which only encodes at level 2 and so slightly overstates sizes;
   3. system zlib at level 6 through the `CZlib` system-library target, for Linux without the `brotli` package (`apt install brotli` gives the real number).

   I shelled out rather than adding a Swift package because I could not confirm a maintained Swift brotli encoder. The CLI is the reference implementation and is packaged on macOS (Homebrew) and every Linux distribution. *Tests:* `CompressionTests` (every method compresses, brotli is the default where present, brotli beats zlib on HTML, and the report records the method).
8. **308 and 307 everywhere.** Route history now answers with 308. `_redirects` writes 308 for permanent and 307 for temporary moves, for both history and `PageError.redirect`. The trailing-slash redirect was already 308. *Tests:* `RedirectCodeTests` (page redirects in both directions, on the server and in `_redirects`; history), `RouteHistoryTests.serverAnswersWith308`, and the sample's `/blog/…` redirect.

## Phase 1 leftovers

| Item | What was built | Tests |
| --- | --- | --- |
| `Env` | `EnvConfig` types read once through `EnvReader` (`string`, `int`, `bool`, `url`, `stage`, `secret`, with defaults and optionals). `Env.load` reports every missing or malformed value together; `Env.loadOrExit` prints them and exits with 78. A `Secret` is neither `String` nor `HTML`, prints as `‹KEY redacted›`, and its value is registered: the build fails, and the server returns 500, if any page contains it. | `EnvTests`, `SampleLeftoverTests.envConfiguresTheSite` |
| `500.html` | `Site(error:)` takes an ordinary `PageContent` (default `DefaultErrorPage`). The build writes `500.html`. When a page throws, the server logs the error and responds with that page and status 500, using `dist/500.html` in production; the error's text never reaches the response. | `ErrorPageTests` |
| Query defaults, locale prefixes | Manifest syntax above; the generated code is compiled, run and round-tripped in tests. The sample paginates search with `page: Int = 1`, and an out-of-range page redirects (307) to page 1. | `ManifestDefaultsLocaleTests`, `SampleLeftoverTests.searchIsPaginated…` |
| Per-page cache policy | `PageMeta(...).cache(.public(maxAge: .minutes(5)))`, also `.public(maxAge:sharedMaxAge:)`, `.private(maxAge:)` and `.noStore`. It reaches the development server, the production server (through the page index) and `_headers`. Prerendered pages keep their ETag, so expiry costs a revalidation, not a download. The sample's about page uses `.public(maxAge: .hours(1))`. | `CachePolicyTests` |
| Meta-CSP fallback | `Site(staticHeaders: .metaFallback)` writes the CSP (without `frame-ancestors` and reporting, which `<meta>` cannot carry) and the referrer policy as the first tags in `<head>`, skips `_headers`, and puts every header it could not apply in `BuildReport.unappliedHeaders`; `build` prints them. | `MetaCSPTests` |
| Header assertions | `SkerryTesting.expectHeaders(_:in:server:request:status:headers:)` records a Swift Testing issue per mismatch. `headerProblems` returns them instead, `HeaderExpectation` is `.equals`, `.contains`, `.present` or `.absent`, and `strictSecurityHeaders` holds the default security set. Pass a `SiteServer(site:prebuilt:)` to check production. | `HeaderAssertionTests`, `SampleLeftoverTests.headerAssertionsOnTheSample` |
| Content-model checks | Type errors: `li` outside `ul`/`ol` and non-`li` content in a list; content in void elements (`br`, `hr`); raw `a`, `img` and `input`, which are not exported; `Img` without `alt` (use `Img(decorative:)` for `alt=""`); `Field` without a label (the label is tied to the input by a generated, page-unique id); `Link` always has an `href`. Build errors: a link inside a link, and a remote `Img` origin the CSP blocks. `GetForm(to:)` and `SubmitButton` let the sample's search page work without JavaScript. | `ContentModelCompileTests` (9 rejected snippets, plus a positive control), `ContentModelBuildTests` |
| Linux | Built and tested in the official `swift:6.4` image (Swift 6.4.1, aarch64 Ubuntu): all tests pass (192 as of 2026-10-21, after the landing-page friction fixes: `extraSchema:`, element nesting and layout primitives), both without `brotli` (budgets measured with zlib) and with the `brotli` package installed (budgets measured with `brotli -q 11`). The sample builds to `dist/`, and the production server answers 200, 308 and 404 as on macOS. Two test-only fixes were needed. The compile-check harness now finds the scratch directory by its `checkouts` folder, so any `--scratch-path` works. The brotli test accepts zlib as the measurement where no brotli is installed. No framework code changed. | the full suite, run in Docker |

## Build performance

These fixes come from the 5,000-page benchmark (`../benchmarks/RESULTS.md`, "skerry gaps"). The new numbers are in `../benchmarks/RESULTS-after-fixes.md`.

| Gap | Fix | Tests |
| --- | --- | --- |
| 1. Crash past about 4,090 pages | brotli runs in batches of 500 files, under `Process`'s 4,096-argument limit | `ManyBlobTests` (5,000 blobs; a 4,200-page build) |
| 2. Budget pass cost | <ul><li>routes whose budget is `.off` are not measured;</li><li>sizes are cached in the page index by ETag and method, so unchanged pages are not re-measured;</li><li>brotli batches run in parallel, over hard links to the written files.</li></ul>On the 5,000-page benchmark, the external `brotli` processes (with their hard links and temporary files) cost about 2.5 s of a 3 s fresh build. So the default `Budgets(measurement: .estimate)` measures each page in its render task: brotli level 2 from Apple's Compression framework, or zlib level 6 on Linux. Both overstate the size of precompressed `-q 11` files by about 20% on the benchmark corpus, so budgets err on the safe side, and the report labels the numbers as an estimate. With the estimate in-process, the budget pass costs about 0.06 s on 5,000 pages, against about 2.5 s for the external `brotli` processes. `Budgets(measurement: .exact)` runs the `brotli` binary at `-q 11`. The report counts measured, reused and skipped pages and names the method. | `BudgetCostTests` (including the `.exact` opt-in) |
| 3. Quadratic lookup | routes are looked up by path in a dictionary, and each route's path is computed once | covered by `ManyBlobTests` at 4,200 pages |
| 4. Date formatters per call | ISO 8601 and HTTP dates are formatted by hand from `gmtime_r`; the display `DateFormatter` is cached per language behind a lock | `DateFormattingTests` (matches `ISO8601DateFormatter`; 200 concurrent calls) |
| 5. Pipeline shape | <ul><li>pages render on every core (`StaticBuilder.concurrency`), with results kept in route order;</li><li>each page is written as soon as it renders, without `.atomic`;</li><li>a file is skipped when its ETag (pages) or bytes (other files) match;</li><li>files the previous build wrote and this one did not are removed.</li></ul>`dist/` is no longer deleted. The page index is marked incomplete while a build runs, and the production server refuses an incomplete build. | `PipelineTests` (identical output at concurrency 1 and 16; unchanged files keep their mtime; stale files removed; failed build marks the index) |
| 6. Server in every build | Hummingbird moved to the `SkerryServer` target and product, then to its own package, and on 2026-12-23 behind the `Server` trait (see Layout) | `PackageLayoutTests` |

## JSON-LD validation (phase 1 gate)

The JSON-LD was checked offline with `SkerryTesting.SchemaOrgValidator`. `swift test` runs it on every page of the sample site and on every `PageKind`, under both publisher types. For each page it checks that:

- the page has exactly one `application/ld+json` block, it is valid JSON, and its `@context` is `https://schema.org`;
- every `@type` is a known schema.org type, and every property is defined for that type or one of its ancestors;
- `@id` values are unique absolute URLs, and every `{"@id": …}` reference resolves inside the graph;
- dates are ISO 8601, and `url`/`sameAs` values are absolute;
- the properties Google requires are present (Article/BlogPosting: headline, a named author, datePublished; DiscussionForumPosting: author, datePublished, text; ListItem: position and url; HowTo: name and steps; ProfilePage: a named mainEntity; AggregateRating: value and count). Recommended properties are reported as warnings.

The table also covers the `extraSchema:` types: `SoftwareSourceCode`, `SoftwareApplication`, `Offer`, `FAQPage`, `Question` and `Answer` (see Structured data, titles and meta tags).

Result: every sample page passes with no errors. The only warning is "Google recommends image" on the three posts, because social images come in phase 2. A test also confirms that the validator catches a bad `@context`, an unknown type, an unknown property, a malformed date and a dangling `@id`.

**Limits of this check.** The type and property table is a hand-written subset of schema.org, covering only the types Skerry emits. Google's rules come from memory of Search Central and were not re-checked against the current docs. **No online validator was run**, since that means submitting the pages to a third-party service. To get a second opinion:

1. Run `swift run --package-path Examples/SampleSite SampleSite build`.
2. Paste the `<script type="application/ld+json">` block from `dist/index.html`, `dist/about/index.html` and `dist/posts/typed-routes/index.html` into https://validator.schema.org and https://search.google.com/test/rich-results (code snippet mode).
3. Expect 0 errors. The Rich Results Test should show "Article" for posts and may warn about the missing `image`.

## Developer commands: new, dev, build, preview

The first-hour path in Getting started rests on four commands (DESIGN.md, Developer tooling; Adoption, item 1).

- **`new`.** The `skerry` tool writes a project from one of four templates: `landing`, `blog`, `docs` and `app`. Each has `Package.swift` with the build plugin applied, `routes.manifest`, `main.swift`, a layout built with the layout primitives, two to four pages, a stylesheet for colors and type, a test target using `SkerryTesting`, `.gitignore` and a README that explains each file. All four are static-only. The templates are resource files in `Sources/SkerryScaffold/Templates/`: `common/` plus one folder per template, with `__Target__` in paths and `{{Target}}`-style placeholders in text.
- **`dev`.** `swift run skerry dev` builds the site in debug, runs its `build` into `.build/skerry-dev/` in the development stage (unless `SKERRY_STAGE` says otherwise), and serves that folder on port 4321 with the tool's preview server. It looks at `Sources/` and `Package.swift` every 0.25 s, builds again on a change and tells the open pages to follow; see [Following a save](#following-a-save-phase-4a). The server stays up, because it reads the files and both rule files on every request. A failed build leaves the previous output being served. `--host` and `--port` go to the server; other options, such as `--image-cache`, go to `build`. A static-only site's executable has no server: `swift run MySite dev` and `preview` exit with the command to use, and `serve` says the site was built without a server, as before. A site with a server (`ServerCommand`) keeps `dev`, which renders every route per request through Hummingbird on port 4321, so on-demand routes work; the tool sees `SkerryServer` among the product's dependencies and restarts that process after each rebuild instead.
    - *Why the site has no server.* The first version put `dev` in `SiteCommand`, rendering every route per request through `SkerryHTTP`. That made the `Skerry` core depend on the server, so every site compiled it, production builds included: 0.46 s (3%) of a cold compile of the benchmark site on an M5, 4.1 s (8%) in the `swift:6.4` image on 4 cores (see Phase 2 gate). Rendering on request bought nothing a static-only site needs, since all its routes are prerendered and a build of the templates takes 0.6 s in debug.
    - *Why a tool and not a command plugin.* `dev`, `build` and `preview` were first `swift package --disable-sandbox astro …`, through an `AstroCommand` plugin. Declaring that plugin cost every site 0.33–0.40 s on every no-op build on macOS, a third of a 1.1 s no-op, though a build never runs it (Phase 2 gate, runs D to H). The tool does what the plugin did without SwiftPM's plugin API: it finds the site's executable, and whether it links `SkerryServer`, in `swift package describe --type json`, and builds with `swift build --product` and `--show-bin-path`. `swift run` releases the build lock before the tool starts, so its own `swift build` calls work. That also drops `--disable-sandbox`, and `swift build` in another terminal no longer waits for the whole `dev` session.
- **`build`.** `swift run skerry build` builds the site's executable in release and runs `build --out dist`, passing the environment (`SITE_URL`, `SKERRY_STAGE`) through. With several site executables, `--product` picks one, for `dev` too.
- **`preview`.** `StaticSitePreview` serves a folder the way Cloudflare Pages documents. The first matching `_redirects` rule applies, even over an existing file; `200` rules are rewrites, and the default status is 302. Trailing slashes are ignored when matching, as on Netlify. Next comes the file: `/about` and `/about/index.html` redirect to `/about/` with 308, and `/terms` serves `terms.html`. Then `404.html` with status 404. Every matching `_headers` rule applies to whatever was served, but not to redirects. Repeated headers are joined with `, `, `! Name` removes one, and the host's default `Cache-Control: public, max-age=0, must-revalidate` fills in when no rule sets it. `_headers`, `_redirects` and dot files are never served. Both rule files are re-read on every request, so a rebuild shows up without a restart. `swift run skerry preview` (in a project) and `swift run --package-path … skerry preview --dist <dir>` both run it, and neither compiles the site.
- **Checked in a browser** (Chromium, in the desktop app's browser pane): on a production build's preview, an injected `<style>` is blocked by the CSP and reported in the console. `upgrade-insecure-requests` does not break `http://127.0.0.1` subresources, and HSTS is ignored over plain http. The docs template's sidebar stacks above the text at 375 px, with no horizontal scroll.

*Tests:* `HostRulesTests` (pattern matching, placeholders and splats, header merging and detaching, redirect statuses, query strings, malformed lines), `StaticSitePreviewTests` (pages, assets, pretty URLs, redirects before files, rewrites, 404 with headers, files that must not be served, ETag and 304, methods, the startup summary), `LocalHTTPServerTests` (a raw-socket round trip, HEAD, a malformed request, a discarded POST body, the port-in-use message, request parsing), `PreviewTests.previewMatchesTheProductionServer` (a real build previewed: the same statuses, bodies, security and cache headers and redirects as `SiteServer(prebuilt:)`), and `ScaffoldTests` (every template's files, no unfilled placeholders, a static-only manifest, names, dependency paths, and every Swift snippet in Getting started is a generated file). `TemplateBuildTests` runs only with `SKERRY_TEMPLATE_BUILD=1` and in CI's `linux-templates` job. It runs `skerry new` for each template, then `swift build --build-tests`, `swift test`, and either `swift run skerry build` (landing) or the site's `build` (the rest). It then previews the result. `SitePackageTests` checks how the tool finds the site in `swift package describe` output. On an M-series Mac all four took 56 s together with the plugin: about 8.5 s to compile each project, 0.7 s for its tests, 0.6 s for a debug site build and 15.6 s for the release build. In the `swift:6.4` image on the same Mac they take 40 s.

**The first hour, timed** (Getting started from a fresh clone on an M-series Mac on AC power, 2026-10-22, with the commands then still in the `astro` command plugin; the tool runs the same builds, and has not been re-timed. Elementary was already in SwiftPM's cache, and fetching it fresh adds 1.2 s):

| Step | Cold | Warm |
| --- | --- | --- |
| `swift run … skerry new my-site` | 6.9 s | 0.8 s |
| `astro dev`, until the first page loads | 10.3 s | 1.3 s |
| Save a Swift file, until the new page is served | – | about 4 s |
| `swift test` | 3.4 s | – |
| `astro build` (release) | 15.8 s | 3.0 s |
| `astro preview`, until the first page loads | 1.1 s | 1.4 s |

## Deviations from DESIGN.md and open questions

1. **Typealiases are generated only for a manifest route enum named `Route`** (decision 2). The plugin cannot see Swift declarations, so a hand-written `enum Route` still needs the two typealias lines; the manifest is the signal. Generated files land in the plugin's work directory, so editors show them only after a build.
2. **The route table is a manifest** (decision 1, option (a); the reasons are above). Parameters are `String` and `Int`, optional or with a default. A query item without a default stays optional (`q=:query` gives `String?`), not the required `String` of DESIGN's `case search(q: String, page: Int = 1)`. That keeps existing manifests and call sites working; write `q=:query=` for a non-optional `String` that defaults to `""`. Locale prefixes cover only the URL. `hreflang`, per-locale sitemap alternates and String Catalogs wait for the i18n design.
3. **Route-to-page mapping** is a `Site(page:)` closure plus a `pages` list used to enumerate routes. DESIGN does not say how pages are registered. Each route's rendering mode is read from the page type it maps to.
4. **Request access is split by protocol** (decision 4). A page that conforms only to `Page` compiles but fails the build with a message, since Swift cannot forbid conforming to a refined protocol's base. **The rendering mode has one source: the page type.** It used to be declared twice, as an `on-demand` option in the manifest and by the page's protocol, with a build check that they agreed. Now `Routable` has no `rendering` property, the manifest rejects `on-demand` and `prerender` with a message saying to remove them, and `Site.rendering(of:)` reads the mode from `Site.page(route)`.
   - *Why the page type and not the manifest:* the page type cannot be left out, because its protocol decides what `load` receives, so it is already checked by the compiler. A manifest flag is a string that only a build check could tie to the code, and it would also need a convention for hand-written route enums. Moving a route between modes now means changing one page's conformance.
   - *What it costs:* a route's mode needs the `Site`, not just the route value. Everything that asks (the static build, the server, cache headers, the history check, `checkEveryRoute`) already has the site. A Wasm client that needs the mode without the site would need it generated again (phase 5).
   - *Tests:* `CoreTests.renderingComesFromThePageType`, `PageKindTests.thePageKindDecidesTheRenderingMode` (the same route switches mode, and its `Cache-Control` follows), `RouteManifestTests` (no `rendering` in the generated code; `on-demand` rejected), and the sample's `search` route.
5. **Headings.** `h1`–`h6` are not exported. `Heading` takes its level from nesting: a sectioning element (`Section`, `Article`, `Aside`, `Nav`) goes one level deeper only after a heading has appeared around it. That makes a post's `Article` title an `h1`, while cards in a section on the home page become `h3`. The DESIGN example uses lowercase `article`/`h1`.
6. **Escape hatch and content model** (decision 5, leftovers item 7). Lists, images and inputs are typed (see Phase 1 leftovers). The checks that cannot be types run at build time on rendered pages: nested links, remote image origins against the CSP, inline styles, and the one-JSON-LD-graph rule. The server only logs them, so a page that breaks one on demand is still served. Other tier-1 rules are not checked yet: table `scope`, `dl` structure, and labels for future form controls.
   Escape hatch: Site code imports `Skerry`, which re-exports only a curated set of Elementary elements, so `HTMLRaw` and Tier 3 tags (`b`, `i`, `u`, `s`, …) are not in scope. The plugin fails the build on `import Elementary` outside `EscapeHatches.txt`. The scan is line-based, so an import hidden inside a `/* */` block comment that spans lines would be flagged, not missed. Only targets that use the plugin are checked. If site targets enable `MemberImportVisibility`, modifiers such as `.attributes(...)` would need `import Elementary`, which would then have to be allowlisted; re-exporting those modifiers from Skerry is the fix if that happens.
7. **Attribute escaping.** Elementary escapes `&` and `"` in attribute values and leaves `<` as is. That is safe inside quoted attributes per the HTML spec, but it means a raw grep for `<script` also matches `og:title` content. The JSON-LD block escapes `<`, `>`, `&`, U+2028 and U+2029.
8. **URL policy.** Paths end in `/` and canonical URLs are absolute. The `SkerryTesting` sketch in DESIGN shows a relative `/posts/hello`. The server answers non-slash paths with a 308.
9. **Not done in phase 1.** Built since the first version: `Env`, `500.html`, typed query parameters with defaults, minimal locale prefixes, per-page cache policy, the meta-CSP fallback, header assertions and content-model checks (see Phase 1 leftovers), then `Site(redirects:)` (Redirects), breadcrumbs from the route hierarchy (Breadcrumbs), and the rendering mode taken from the page type alone (deviation 4). Still open:
   - `hreflang`, String Catalogs and full i18n routing;
   - typed cookies;
   - Linux beyond the Docker run (deviation 14).

   The 5,000-page benchmark has run, together with its fixes (see Build performance and `../benchmarks/RESULTS-after-fixes.md`).
10. **Security headers** follow the DESIGN defaults table, and the values were checked against MDN and the OWASP HTTP Headers Cheat Sheet:
    - every reporting policy names its endpoint on the server: CSP has `report-to default` plus `report-uri /_skerry/reports` for browsers without `report-to`; Integrity-Policy has `endpoints=(default)`; COEP has `report-to="default"`;
    - Permissions-Policy has no field for an endpoint, so its reports go to `default` in the browsers that send them;
    - static hosts get no reporting, since they have no endpoint;
    - `PageSecurity.crossOriginIsolated`, a page type's `static let security`, sends COOP `same-origin` and COEP `require-corp`. `.crossOriginIsolated(.credentialless)` is an explicit opt-in, because Safari does not support `credentialless` and leaves such pages un-isolated. An isolated page on a site that allows popups fails the build.

    The package ships no island loader yet. When it does in phase 5, the loader should check `crossOriginIsolated` and fall back to a single-threaded island.

    Because phase 1 ships no scripts, CSP uses `script-src 'none'`. With `.metaFallback`, a `<meta>` CSP is always enforced even when the policy is report-only, and that is listed among the unapplied headers.
11. **Robots and sitemaps**, checked against Google Search Central and the crawler vendors' documentation:
    - **AI crawlers by purpose.** `Robots.Crawler` groups tokens by what the crawler does:
      - training: GPTBot, ClaudeBot, Google-Extended, Applebot-Extended, CCBot, meta-externalagent;
      - AI search: OAI-SearchBot, Claude-SearchBot, PerplexityBot, meta-webindexer;
      - user-initiated fetchers: ChatGPT-User, Claude-User, Perplexity-User, meta-externalfetcher, which may ignore robots.txt.

      `.blockAICrawlers()` blocks training only, and `.blockAICrawlers(.training, .search)` also leaves AI search products. `.blockAICrawlers([...])` still takes named tokens. Bytespider was dropped (no primary source, row 47), and so was the old default of blocking every listed crawler.
    - **Sitemap size.** The sitemap splits into an index past 50,000 URLs or 50 MB uncompressed, whichever comes first, and each file stays under both limits.
    - **What the sitemap leaves out.** `noindex` pages and routes that robots disallows are left out. On-demand routes appear only when their page lists them in `sitemapRoutes(in:)`.
12. **`SiteLayout` uses `pageHeader`/`pageFooter`** rather than `header`/`footer`, because those names would shadow the elements inside the layout.
13. **Production serves `dist/`, development renders** (decision 6). Errors go to the site's error page with status 500 and `Cache-Control: no-store`. The error is logged to stderr and never shown. If the error page itself fails, the response is plain text. The production server reads files from disk on each request, with no in-memory cache. Hashed assets come from `dist/_skerry/` and fall back to the resource bundle. A prerendered route missing from `dist/` gets the built 404 rather than a render. Prerendered and on-demand routes also differ in cache headers (`public, max-age=0, must-revalidate` with an ETag, versus `private, no-cache`).
14. **Linux runs in Docker only.** The suite passes in the `swift:6.4` image on aarch64. `Time`'s `DateFormatter` output and `Bundle.module` lookup match macOS, since the HTML snapshots pass unchanged. Not tried: x86_64 Linux, other distributions, and a deployed Linux server behind a real host.
15. **Anchors are declared per page type** (decision 3), not generated by the plugin, so a page's `Anchors` enum and its `Heading(…, id:)` calls can drift. The build catches a declared anchor that a link uses but the page does not render, though not an unused case. The owner check runs at build time rather than compile time, because `Link(to:)` resolves the page type from a runtime route value. Headings without an `id:` get no automatic id.
16. **Budgets measure brotli** (decision 7) through the `brotli` binary when present, else Apple's level-2 brotli, else zlib. The method is reported, so numbers from different machines are not silently compared. Phase 1 has no images, scripts or islands to measure, so only HTML, CSS and the favicon count. The favicon counts as a request but not against the image budget. Lazy images, third-party resources, and comparing against the previous build in CI are not implemented. `Severity` is meant to be shared with the accessibility checks when they land.
17. **Route history limits.** Collision checks for patterns with captures cover two cases: the placeholder form parses as a current route, or a built route matches the pattern. A pattern that only overlaps an on-demand route with different literals is not caught. For a pattern entry, the target cannot be checked until a concrete old URL is known (from the previous sitemap). The sitemap-diff warning needs the previous deploy's output on disk; fetching the live sitemap is not implemented. All redirects now use 308 or 307 (decision 8). Hosts that read `_redirects` honour those codes, and meta-refresh pages have no status code at all.
18. **`extraSchema:` takes hand-written node types.** DESIGN shows `extraSchema:` taking the generated `Schema.*` types. Those are still a spike, so the parameter takes `[any SchemaNode]`, and the framework provides `SoftwareSourceCode`, `SoftwareApplication`, `Offer`, `FAQPage`, `Question` and `Answer`. The generated types can conform to `SchemaNode` later without changing the parameter. `FAQPage`, title templates (`Site(titleTemplate:)`, `PageMeta.exactTitle()`) and custom meta tags (`HeadMeta`) are not in DESIGN.md. `FAQPage` is its own node with `isPartOf` the site, rather than replacing the page's `WebPage` node.
19. **Layout primitives, where they differ from DESIGN's sketch.**
    - *One stylesheet per set of rules, not one per site.* A page links only the rules it used, in a file named by their hash. That keeps rendering one page at a time, keeps the server able to render on demand, and lets pages with the same primitives share a file. It costs one extra request per page, and a site with many different layouts ships several small files. Merging them into one site stylesheet needs a pass after every page has rendered, which is better done with the lightningcss pipeline (CSS strategy).
    - *The server serves layout stylesheets from memory*, keyed by hash, once it has rendered a page that links one. Behind a load balancer, an instance that has not rendered that page answers 404 for the stylesheet. Prerendered pages are not affected, since their stylesheets are in `dist/`.
    - *Stacks stretch their children by default*, as CSS does, where SwiftUI centers them. Pass `alignment:` to change it.
    - *Spacing takes lengths, not tokens.* The Ergonomic APIs table writes `Stack(.vertical, gap: .md)`; the Layout primitives section writes `spacing: 12`. This follows the Layout primitives section. Spacing tokens wait for design tokens (CSS strategy).
    - *`.adaptive` columns* use `minmax(min(<minimum>, 100%), 1fr)` rather than `minmax(<minimum>, 1fr)`, so one column can shrink below its minimum on a narrow screen instead of scrolling sideways.
    - *A horizontal `ScrollView` lays its children out in a row*, so snapping applies to each child without an inner stack. With a `label:` it becomes a named, focusable region, so keyboard users can scroll it.
    - *`.collapse(below:)` wraps the stack in a `div`* that is the query container, since an element cannot query its own size. The wrapper fills the width its parent offers, because a query container cannot take its width from its content. Modifiers after `.collapse` apply to the wrapper.
    - *`.frame(maxWidth: <length>)` centers the element* (`margin-inline: auto`), as SwiftUI's frame does, and uses `box-sizing: border-box` so padding stays inside the width.
    - *`.safeAreaPadding` replaces `.padding` on the edges it names*, since CSS cannot add two paddings on one edge; pass the extra length to `.safeAreaPadding` instead. Using it switches the page's viewport to `viewport-fit=cover`, without which the insets are zero. Leading and trailing take the larger of the left and right insets.
    - *Not done:* lightningcss processing (the rules are written already minimal and unprefixed), the "Layout for SwiftUI developers" guide, and the dev toolbar's flex and grid overlays.
20. **The 320 px reflow check is partial.** DESIGN asks for each page to be checked at 320 px wide, with horizontal scrolling as a WCAG 1.4.10 warning. That needs a layout engine: text wrapping, images, tables and hand-written CSS all decide the width, and the build has no browser. The build warns only on fixed widths that the primitives declare (deviation 19 and Layout primitives). The full check belongs in the Playwright job DESIGN plans, which CI does not have yet. The landing page's port was checked by hand in a browser at 320 px.
21. **What the inline-style check covers.** It reads the finished HTML, so it catches `style` attributes and `<style>` elements however they got there. Both are always errors today, because `SecurityPolicy` has no way to allow inline styles. If a style hash or `'unsafe-hashes'` option is added, the check should accept what the policy allows. Inline `<script>` elements are not checked yet, though `script-src 'none'` blocks them too, and the JSON-LD block is the only one the framework writes.
22. **Follow-ups, out of scope here.** Typed class names (checked against the site's stylesheets) and a contrast check (DESIGN, Accessibility, Severity policy) were left out of this change. So were spacing tokens, merging layout rules into one site stylesheet, the Playwright reflow job and the inline-script check.
23. **Phase 2 scope.** Built: the gate items, which are the libvips binding, `Image` with symbols from `Assets/`, the encoded-variant cache, local `FontFamily` with metric fallbacks and preloads, and image sitemap entries. Not built yet, in the order the draft scope gives:
    - font providers with the `.download` mode, the `FontProvider` protocol and its capabilities, `swift package skerry fetch` and the lockfile;
    - icons and the sprite, with the Swift SVG pass (the "SVG handling" row);
    - asset catalogs;
    - the component gallery;
    - social cards;
    - `Video`.

    `FontFamily.Provider` has only `.local`, and `FontFamily` has no `weights:`, `styles:` or `subsets:` parameters, since local files carry their own.
24. **Font files are symbols, not path strings.** DESIGN writes `.file("Fonts/Brand-Regular.woff2", weight: 400)`. Here the plugin generates `FontFile.fontsBrandRegular` from `Assets/Fonts/Brand-Regular.woff2`, so a missing file is a compile error, like `PublicAsset` and `ImageAsset`. `weight:` and `style:` are optional and default to what the file's `OS/2` and `head` tables say. Symbol names come from the path without its extension.
25. **`FontUse` is a typealias of `FontFamily`.** That lets `[FontUse]` hold `.brand` and `.brand.preload(weights: [400])` with the same symbols.
26. **The CSS variable comes from the family name** (`"Source Serif 4"` → `--font-source-serif-4`), not from the Swift symbol name, which the runtime cannot see. `FontFamily.cssVariable` and `cssValue` give it to Swift code.
27. **One font stylesheet per site, linked from every page.** A page's `fonts` (through `UsesFonts`) decides its preloads and is checked against `site.fonts`. DESIGN's "Page writes the `@font-face` rules" would mean a stylesheet per combination of families. `@font-face` costs nothing until the font is used.
28. **Fallback metrics.** The built-in metric fonts are Arial (for `.sansSerif` and `.systemUI`), Times New Roman (`.serif`) and Courier New (`.monospace`), as in Astro and Next.js. Their metrics were measured once from the macOS copies and stored as constants. The average width uses its own weighting (English letter frequencies plus the space), applied to both fonts, rather than capsize's table. `local("Arial")` is not present on most Linux and Android systems, the same limitation Astro has.
29. **`Image(…, priority: true)`** is the spelling for the hero. Lazy images get `sizes="auto, 100vw"`, not a bare `auto`, so browsers without `auto` read `100vw` explicitly. GIF sources become a still PNG fallback plus AVIF and WebP. Animation is not kept. AVIF, HEIC and SVG sources are rejected in `Assets/`: SVG waits for the SVG pass and goes in `Public/` until then.
30. **Assets are a module of their own, `SkerryAssets`, set up through properties.** DESIGN.md has `Image` and `Font` among the core built-ins and configures fonts with `Site(fonts:)`. Here they live in the `SkerryAssets` target, which the core reaches through a small `SiteExtension` point: records a page makes while rendering, head preloads per page type, a build step that writes files and returns budget contributors, sitemap images, and server responses. Sites without assets don't import the module, so they don't compile it.
    - **Settings are properties on `Site`, not initializer parameters:** `site.fonts`, `site.images`, `site.imageEncoder` and `site.imageCacheDirectory`. Another module cannot add parameters to `Site`'s initializer.
    - **Pages that preload fonts conform to `UsesFonts`:** `struct PostPage: PrerenderedPage, UsesFonts { static let fonts … }`. Another module cannot add a requirement to `PageContent`.
    - **The libvips encoder is a package of its own, `skerry-images`.** With its system library declared in this package, SwiftPM evaluated libvips' pkg-config on every build of every site, costing about 2 s per build. On 2026-12-23 it moved to its own repository, so that a site can install it by URL. `SkerryImages` re-exports `SkerryAssets`.
    - **`PlaceholderImageEncoder` is in `SkerryAssets`,** so `SkerryTesting` stays free of asset code. The sample's pages (`SampleSiteKit`) set no encoder: the sample's executable sets `.libvips`, and the sample tests set the placeholder.
31. **The image cache is `.skerry-build/images/` in the working directory.** The output directory's marker *file* is also named `.skerry-build`, inside `dist/`. Same name, different places. The cache stays outside `dist/`, so it survives a clean output and CI can cache it on its own.
32. **Image budgets** count each critical-path image as its largest variant in the best format, a worst case for a wide screen, since the build cannot know the viewport. Lazy images are reported but not budgeted. Preloaded fonts count as requests, not bytes: `Budget` has no font field.
33. **Not done for images:** the sample's posts have no social image, so their "Google recommends image" warning remains. Variants are not checked against the CSP `img-src` (they are same-origin). `Image(sources:)` shows other images in dark mode or a narrow window; `Picture` does the same for files in `Public/`, one file each, with no resizing. A `SocialImage` from `Assets/` uses the default JPEG quality, not `site.images`.
34. **How the plugin handles thousands of assets.** Three problems surfaced in the 5,000-image benchmark, each fixed:
    - **Too many inputs.** Listing every asset as an input of the codegen command made the build fail with "unable to spawn process '/usr/bin/sandbox-exec' (Argument list too long)". The plugin now writes `assets-inputs.txt`, one line of path, size and modification time per file, into its work directory. It rewrites the file only when a line changes, and the command depends on that file alone. `Public/` still lists its files individually, and would hit the same limit at a few thousand files.
    - **Re-reading on every edit.** `Assets/` now has a build command of its own. When one command did everything, it depended on every Swift file (for the import check), so editing any Swift file re-read and re-hashed all the images.
    - **A large generated file.** Image symbols are computed properties that index into one raw string, the `ImageAssetTable`, which is parsed at first use, rather than one `ImageAsset(...)` initializer call per image. With 5,000 images the old form cost about 20 s and 2.2 GB of compiling on every edit; the table form compiles in under a second.
35. **AVIF effort depends on the build:** 0 in debug builds and on the development stage, 4 in release builds for staging and production, overridable per site or with `SKERRY_AVIF_EFFORT` (see Images and fonts). A debug build's HTML names different AVIF variants than a release build's, so macOS-against-Linux parity is checked between builds of the same configuration.
36. **The developer commands are a tool, not a plugin.** DESIGN.md lists `swift package astro new|dev|build|preview`. They are `swift run skerry …` instead, because a declared command plugin slows every site's no-op build (Developer commands, `dev`). `new` runs from the clone with `swift run --package-path skerry skerry new my-site`, since an empty folder has no package to run it in. Other options considered for `new`: `swift package experimental-install` puts the tool on `PATH` but is still experimental; Homebrew or Mint need a published release; `swift package init` followed by a plugin step is two commands and leaves `init`'s files to delete. Once Skerry is a package at a repository root, `swift run --package-url` (or an install command) can replace the clone.
37. **New projects depend on Skerry by URL.** `new` writes `.package(url: "https://github.com/Skerry-swift/skerry.git", .upToNextMinor(from: "0.2.1"))`, with the version in `SkerrySource.latestRelease`, set in the commit that is tagged. A test checks that the install steps clone the same version. Before 1.0 a minor version may break a site, so sites take only patches on their own. `--skerry <path>` uses a local copy instead, relative when it is within three folders of the project and absolute otherwise. SwiftPM names a path dependency after its folder, so `.product(name:package:)` then uses that folder's name: `src` for a clone mounted at `/src` in Docker, which the Linux template test caught. Until 2026-12-23 every project depended on the clone by path, and built only where the clone sat beside it.
38. **No sandbox flag.** As a command plugin, `astro dev|build|preview` needed `swift package --disable-sandbox` on macOS: SwiftPM's plugin sandbox blocks `bind()` even when the plugin declares `.allowNetworkConnections(scope: .local(ports: []))` and the user passes `--allow-network-connections local` (tested with a toy plugin running `python3 -m http.server`), and it blocks writing `dist/`. A plugin command also held the package's build lock until it stopped. The tool started by `swift run` runs outside both, so neither applies.
39. **What `dev` does not do yet.** It reloads the browser over SSE and skips the compiler for `Public/` and `Content/` edits since phase 4, but shows errors in the terminal, not in an overlay, and an edited image or font in `Assets/` still compiles. `new` writes one site target and a test target, not DESIGN's "shared, server and client targets, a sample page, a content folder", because there are no client targets yet; only the blog has a content folder.
40. **Templates.** `app` is a placeholder for the planned `AppSite`, since skerry-apple doesn't exist yet: ordinary pages filled from an `AppInfo` enum, with a comment pointing at `AppSite`. No template uses `Image` yet. Encoding needs the libvips encoder from the separate skerry-images package, and libvips installed on the machine (`brew install vips`, or `libvips-dev` on Linux). That would make the first build depend on a system library a new user may not have, so images are a follow-up: an opt-in `--images` flag on `new`, or images in the `landing` and `app` templates once there's an encoder that needs no system library. None of the templates needs the server. Blog posts are Markdown since phase 4b; docs topics are still Swift values. The templates' styles are plain CSS with `light-dark()`. There is no contrast check in the build yet, so the palette was checked by hand against WCAG AA. Text and links on both backgrounds score 5.25:1 or more in light mode and 7.19:1 or more in dark mode, and white on the buttons scores 5.18:1 or more.
41. **Follow-ups found here.**
    - `Render.swift` and `Elements.swift` call Elementary's deprecated `.environment(_:_:)`, so every new user's first build prints a page of deprecation warnings. The plugin hides warnings, but `swift build` shows them. The fix is the rename the warning names, left for its own change now that phase 2's edits to `Render.swift` have merged.
    - Browsers request `/favicon.ico` even when a page declares an SVG icon, and get a 404. The build could write one.
    - The CI example (`Examples/CI/github-actions.yml`) assumes the site can resolve Skerry, which a path dependency can't do in a site's own repository (deviation 37).
42. **Feeds before content collections.** DESIGN.md builds `Feed` from a `Collection` in phase 4. `.feed` takes a closure returning `FeedItem`s, the same shape as `routes(in:)`, and since phase 4b the closure can read a collection's entries. Items carry a plain-text summary, not rendered content: rendering a page's components outside a page (relative links, layout stylesheets, images the build must encode) needs the collection's Markdown pipeline to decide what a feed body is.
43. **Forms and actions, where they differ from DESIGN's sketch.**
    - *Actions are listed in `site.actions`*, not bound to a route. A hidden `_action` field names the one to run, and the token ties it to the page and the session. A form for an action the site does not list is a build problem.
    - *Fields are declared in `FormInput.fields`* with key paths, since the core has no macros to read them from the type.
    - *The enhancer is inline*, allowed by its hash, because browsers do not reliably match a CSP hash to an external script. It parses answers with `DOMParser`, not `setHTML`.
    - *A refusal without JavaScript is a plain page* unless the error enum has a case for it (`error(for: Refusal)`), which then shows in the form.
44. **Phase 3b, where it differs from DESIGN's sketches.**
    - *JSON calls have their own URL*, `/api/<action>`, instead of content negotiation on the page's: a program has no page, and OpenAPI needs one path per action. The API is off until `site.actionsAPI` is set.
    - *Cache tags are written with their type* (`Tag.product(id)`), since a context generic over the route cannot infer a site's tag enum from `.product(id)`. Route rules are a closure, because route cases with values cannot be dictionary keys.
    - *There is no `.private` or per-user caching.* A page that depends on its visitor is not stored. The key is the route's path rather than following `No-Vary-Search`, which comes to the same thing for parameters the route does not have.
    - *The database needs a trait*, for the reason the server does (it was a package of its own until 2026-12-23), and `db migrate` is a command of the site's executable, not a SwiftPM plugin.
    - *Dates in SQLite* are ISO 8601 text, to the millisecond.
    - *Not done:* CDN cache providers, the `.sql(…)` collection loader (phase 4 has collections), typed `data` in OpenAPI, `Idempotency-Key`, issuing and refreshing access tokens, the MCP tool, and file uploads, which the API table lists under 3b but the phase's scope row does not.
45. **Phase 3c.** `DESIGN.md` has no phase 3c yet; this is middleware and file uploads, chosen after 3b. Where it differs from the design:
    - *The build checks requirements, not middleware.* DESIGN says it checks "any route whose middleware needs a request", but middleware is a closure the build cannot look into, so the rules it checks are `site.requirements`.
    - *Requirements are the site's own values*, since Skerry does not know what a user is: the design's `.requires(.signedIn)` is `requires: [.signedIn]`, with `signedIn` written by the site.
    - *`PageError.forbidden`* is new, for visitors whom signing in would not help. Code that switches over every `PageError` needs a case for it.
    - *The field is `.file(…)`* on `FormField`, like the others, with `UploadedFile?` in the input, rather than a `FileField` type.
    - *Not done:* several files in one field, files in the JSON API, and sending people back to the page they wanted after they sign in.
46. **Phase 4b, where it differs from DESIGN's sketches.**
    - *swift-cmark, not swift-markdown.* swift-markdown wraps swift-cmark, and compiling it took about 7–9 s against about 3 s, for a tree API that Skerry does not expose. No public type mentions either.
    - *A decoder of Skerry's own over Yams.* Yams parses the YAML, but its own decoder's errors carry no line numbers and it ignores keys the type does not have.
    - *Content needs a trait*, for the reason the server and databases do: without it a site still resolves only Elementary.
    - *The name `Collection`* hides the standard library's protocol in files that import `SkerryContent`; write `Swift.Collection` there for that one.
47. **Phase 4c, where it differs from DESIGN's sketch.**
    - *Tags, not a channel type.* `Live(.comments(post.id))` is `Live(Tag.comments(post.id))`: the cache's tags already name what a page shows, and actions already invalidate them, so there is no publish call to forget.
    - *The page is the fragment.* The server renders the whole page and sends the parts that changed, instead of rendering components on their own. That repeats some work, and in return updates pass the same middleware and requirements as the page.
    - *On-demand pages only*, since the server has to render the page for the visitor.
    - *A stream ends when the browser leaves.* Hummingbird keeps a half-closed connection, so without that a closed page held its place until a write to it failed, up to 40 s later.
48. **Highlighting is a small scanner, not SwiftTreeSitter.** DESIGN proposes tree-sitter with bundled grammars. Each grammar is a generated C parser that every site with Markdown would compile. `Highlight.swift` is 350 lines of Swift with no dependency, and finds keywords, types, strings, comments and numbers from the text alone. It can't tell a function call from a variable, or know a type that starts with a small letter. Its tests hold that it never drops or changes a character and never lets markup through, for every language, on whole source files and on code cut off anywhere.
49. **The documentation is part of the website, not a theme.** DESIGN has a docs site as an example of its own, with search, versions, translations and DocC. The first version is the `/docs/` section of `landing-page`: a Markdown collection with a sidebar, contents, breadcrumbs, and previous and next links, and no JavaScript. The code its pages show is in [`Examples/GuideSite`](../Examples/GuideSite), and `GuideSiteTests` fails when a page shows a line that isn't there or in the sample site, in place of DocC's `@Snippet`. Parts of a `Package.swift` are the exception, and are marked in the files. Not done: search, versions, translations and the API reference.
