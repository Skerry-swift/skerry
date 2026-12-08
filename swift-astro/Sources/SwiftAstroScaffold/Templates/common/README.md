# {{SiteName}}

{{TemplateSummary}} Built with [swift-astro](https://github.com/Skerry-swift/swift-astro): every page is a Swift value, every link is checked by the compiler, and the site ships plain HTML and CSS with no JavaScript.

## Work on it

```bash
swift run swift-astro dev
```

Open http://127.0.0.1:4321/. When you save a Swift file, the stylesheet or `routes.manifest`, the command builds the site again; reload the page to see the change. The first build takes 10–30 s while SwiftPM fetches and compiles swift-astro; later ones take a few seconds.

`swift-astro` is the tool that comes with swift-astro, so `swift run` builds it the first time. `swift build` and `swift test` work in another terminal while `dev` runs; they wait only while it rebuilds.

## Where things are

| File | What it is |
| --- | --- |
| `Sources/{{Target}}/routes.manifest` | Every URL of the site, one per line. The build turns it into `enum Route`, so `Link(to: .home)` is checked by the compiler. |
| `Sources/{{Target}}/Site.swift` | The site's name, address and description, and which page renders which route. |
| `Sources/{{Target}}/Layout.swift` | The header and footer around every page. |
{{TemplateFiles}}| `Sources/{{Target}}/Public/` | Files served as they are. `styles.css` becomes `.stylesCss` in Swift, with a content hash in its URL. |
| `Tests/{{Target}}Tests/` | Checks every page renders, its structured data is valid and its security headers are strict. Run with `swift test`. |

To add a page: add a line to `routes.manifest`, write a struct conforming to `PrerenderedPage`, add it to `pages:` and to the `switch` in `Site.swift`. The compiler points at each place you missed.

## Publish it

```bash
swift run swift-astro build
swift run swift-astro preview
```

`build` compiles in release mode and writes the finished site to `dist/`: one `index.html` per page, hashed CSS and images, `sitemap.xml`, `robots.txt`, and `_headers` and `_redirects` files with the security headers, cache rules and redirects. `preview` serves `dist/` at http://127.0.0.1:4321/ and applies those two files the way Cloudflare and Netlify will, so you can check the page in a browser before you upload it.

Set `SITE_URL` to your real address when you build for production, so canonical links and the sitemap point at it:

```bash
SITE_URL=https://www.example.com swift run swift-astro build
```

Upload `dist/` to Cloudflare Pages or Netlify, which read `_headers` and `_redirects`. Their build machines have no Swift, so build on your Mac or in GitHub Actions and upload the folder; swift-astro's `Examples/CI/github-actions.yml` is a workflow that caches the build.
