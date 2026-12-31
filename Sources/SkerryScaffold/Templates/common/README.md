# {{SiteName}}

{{TemplateSummary}} Built with [Skerry](https://github.com/Skerry-swift/skerry): every page is a Swift value, every link is checked by the compiler, and the site ships plain HTML and CSS with no JavaScript.

## Work on it

```bash
swift run skerry dev
```

Open http://127.0.0.1:4321/. The page follows when you save: at once for the stylesheet, and after a few seconds of compiling for a Swift file or `routes.manifest`. The first build takes 10–30 s while SwiftPM fetches and compiles Skerry.

`skerry` is the tool that comes with Skerry, so `swift run` builds it the first time. `swift build` and `swift test` work in another terminal while `dev` runs; they wait only while it rebuilds.

Skerry stays at the version recorded in `Package.resolved` until you run `swift package update`, so commit that file.

## Where things are

| File | What it is |
| --- | --- |
| `Sources/{{Target}}/routes.manifest` | Every URL of the site, one per line. The build turns it into `enum Route`, so `Link(to: .home)` is checked by the compiler. |
| `Sources/{{Target}}/Site.swift` | The site's name, address and description, and which page renders which route. |
| `Sources/{{Target}}/Layout.swift` | The header and footer around every page. |
{{TemplateFiles}}| `Sources/{{Target}}/Public/` | Files served as they are. `styles.css` becomes `.stylesCss` in Swift, with a content hash in its URL. |
| `Tests/{{Target}}Tests/` | Checks every page renders, its structured data is valid and its security headers are strict. Run with `swift test`. |

To add a page: add a line to `routes.manifest`, write a struct conforming to `PrerenderedPage`, add it to `pages:` and to the `switch` in `Site.swift`. The compiler points at each place you missed. Then add its address to the list of pages in `Tests/{{Target}}Tests/SiteTests.swift`, or `swift test` fails.

## Publish it

```bash
swift run skerry build
swift run skerry preview
```

`build` compiles in release mode and writes the finished site to `dist/`: one `index.html` per page, hashed CSS and images, `sitemap.xml`, `robots.txt`, and `_headers` and `_redirects` files with the security headers, cache rules and redirects. `preview` serves `dist/` at http://127.0.0.1:4321/ and applies those two files the way Cloudflare and Netlify will, so you can check the page in a browser before you upload it.

Set `SITE_URL` to your real address when you build for production, so canonical links and the sitemap point at it:

```bash
SITE_URL=https://www.example.com swift run skerry build
```

Upload `dist/` to Cloudflare Pages or Netlify, which read `_headers` and `_redirects`. Their build machines have no Swift, so build on your Mac or in GitHub Actions and upload the folder; Skerry's `Examples/CI/github-actions.yml` is a workflow that caches the build.

### GitHub Pages

GitHub Pages reads neither `_headers` nor `_redirects`. Add `staticHeaders: .metaFallback` to `Site(…)` in `Site.swift`, after `assets:`, which puts the security policy into each page and turns redirects into small pages; the build lists the headers it has to drop. Set `SITE_URL` to the whole address, with the path for a project site: `https://you.github.io/my-repo`.

In the repository's settings, under Pages, choose **GitHub Actions** as the source, and set `SITE_URL` on the workflow's build step. Then add this job under `jobs:`:

```yaml
  deploy:
    needs: build
    if: github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    permissions:
      pages: write
      id-token: write
    environment:
      name: github-pages
      url: ${{ steps.deploy.outputs.page_url }}
    steps:
      - uses: actions/download-artifact@v4
        with:
          name: dist
          path: dist
      - uses: actions/upload-pages-artifact@v3
        with:
          path: dist
      - id: deploy
        uses: actions/deploy-pages@v4
```
