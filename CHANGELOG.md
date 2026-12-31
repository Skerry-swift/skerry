# Changelog

Skerry follows [semantic versioning](https://semver.org). Before 1.0, a minor version (0.2.0) may change the API and break a site; a patch (0.1.1) does not. New sites ask for patches only, so moving to a new minor version is always your choice.

## Unreleased

- `Style` writes a CSS class from Swift, with `RawCSS` for anything it has no call for, and `.style(_:)` applies it. The rules go in the page's stylesheet, not in `style` attributes.
- `Popover` and `PopoverButton`, a floating panel that needs no script.
- `site.viewTransitions = true` fades between pages in browsers that support it, and `.transitionName(_:)` carries an element from one page to the next.
- `site.speculation = Speculation(…)` has browsers fetch or render pages before the reader opens them.
- `try site.processStylesheets()` runs your stylesheets through [lightningcss](https://lightningcss.dev), which you install: newer syntax such as nesting is rewritten for older browsers, and the result is minified.
- The build fails on inline event handlers, such as `onclick`, and on `javascript:` URLs. The Content-Security-Policy already blocked them in browsers, so they never ran.
- `SkerryTesting` checks a page's accessibility without a browser: `expectAccessible(html)` fails on controls without names, repeated ids, references to missing ids and a page without exactly one `<main>`.
- `Announce` makes a live region that screen readers speak.
- New elements that take their names as arguments: `Region` (a section named by its heading), `Search`, `Table` with a required caption, `ColumnHeader` and `RowHeader`, and `Dialog` with `DialogButton`, which need no script. `dfn`, `bdi`, `bdo`, `ruby`, `rt`, `rp`, `hgroup` and `wbr` are now available.
- Every template scrolls smoothly to a linked heading, unless the reader asks for less motion.
- Indexable images, which all with alt text are unless `indexable: false`, are served at permanent `/media/` addresses and listed in the sitemap.
- `Video`, with required title, description, thumbnail and captions, listed in the sitemap and JSON-LD.
- A `robots.txt` with nothing to disallow says `Allow: /`.
- A production build warns when the site's address is still an example domain.
- The `docs` template is written in Markdown, with a grouped sidebar that folds away on a phone, a list of the headings on each page, previous and next links and a date.
- The `blog` template takes a cover picture for a post, also used in link previews, and shows the newest post large.
- Headers in every template mark the current page.
- The `landing` template has a fuller home title and describes its questions as structured data.
- `Image` takes `sources:` for a different image in dark mode or in a narrow window, resized like the first.
- A social image can come from `Assets/`: `PageMeta(image: SocialImage(.hero, alt: …))`.
- `Img` takes attributes, such as `.attributes(.class("logo"))`, and so does `Image`.
- `Picture` shows a different file in dark mode or in a narrow window, and the browser downloads only the one it shows.
- `skerry new --name "My Site"` sets the site's name, and new sites keep it in one place.
- A failed `skerry build` or `dev` shows the compiler's errors without its command lines.
- New projects' README and the CI example say how to publish on GitHub Pages.

## 0.2.1 (2026-12-25)

Still a public preview: nobody outside the project has reviewed its security, so don't run a production site on it yet.

- `skerry new --template blog` makes a fuller blog: tags with a page each, drafts that only `skerry dev` shows, an Atom feed, "updated" dates, links to the older and newer post, an about page written in Markdown, and styles for everything Markdown can hold.
- A local server that was stopped could take connections meant for the next one opened in the same program. This showed up in the tests, not in `skerry dev`.

Only new blogs change. A site you already have stays as it is, and skerry-images stays at 0.2.0.

## 0.2.0 (2026-12-25)

Still a public preview: nobody outside the project has reviewed its security, so don't run a production site on it yet.

- Code blocks in Markdown that name their language get `<span>`s for keywords, types, strings, comments, numbers and properties, made during the build. Color them in your stylesheet with `.tok-keyword` and the others; the blog template does. `HighlightedCode` does the same for code in a page's Swift.
- `<pre>` in Markdown has `tabindex="0"`, so long lines can be scrolled with the keyboard.
- The website has documentation: a page for each task, from a first site to deploying, with code that is compiled and checked by the tests.
- `Package.swift` asks for Swift 6.4, the version Skerry has needed all along. 0.1.0 said 6.2, so an older Swift failed with a confusing compiler error instead of saying which version it needs.

**Moving from 0.1:** ask for `.upToNextMinor(from: "0.2.0")` in `Package.swift`, for both skerry and skerry-images, and run `swift package update`. No code needs to change. A test that compares the exact HTML of a code block in Markdown will see the new markup.

## 0.1.0 (2026-12-24)

The first release, a public preview. It is ready to try, but nobody outside the project has reviewed its security, so don't run a production site on it yet.

It needs Swift 6.4, on macOS 15 or later or on Linux.

**Pages and the build**
- Pages are Swift values. Routes come from a `routes.manifest`, so a link to a page that does not exist does not compile.
- Static builds with sitemaps, redirects, route history, RSS, Atom and JSON feeds, schema.org data, and security headers with a strict content security policy.
- Checks that fail the build: element nesting, alt text, heading levels, broken links and structured data, secrets in the HTML, and a size budget per page.
- `skerry new`, `dev`, `build` and `preview`, with `landing`, `blog`, `docs` and `app` templates. `dev` follows each save, and skips the compiler for content, styles and other files in `Public/`.

**Images and fonts** (`SkerryAssets`)
- Responsive AVIF, WebP and JPEG images, with the encoder in [skerry-images](https://github.com/Skerry-swift/skerry-images), and self-hosted fonts with matched fallbacks.

**Content** (`SkerryContent`, trait `Content`)
- Markdown collections with typed frontmatter. A mistake fails the build and names its file and line.

**Server** (`SkerryServer`, trait `Server`)
- Pages rendered on demand through Hummingbird, middleware and sign-in rules, and route caching with typed tags.
- Forms that work without JavaScript, with sessions, spam checks and file uploads, and the same actions as a JSON API with OpenAPI (`SkerryActions`).
- Live updates: parts of an open page that follow their data (`SkerryLive`).
- SQLite and Postgres, with migrations and temporary databases for tests (`SkerryDatabase`, trait `Database`).

**Not in this release:** client islands in WebAssembly, sharing code with Swift apps, WebSockets, guided deploys, and a cache or live updates shared between several servers. [The guide](docs/README.md) lists the limits of each part.
