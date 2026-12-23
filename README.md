<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/skerry-mark-dark.svg">
    <img src="brand/skerry-mark.svg" alt="Skerry: a rock and its reflection forming an S" width="160">
  </picture>
</p>

<h1 align="center">Skerry</h1>

<p align="center">An HTML-first web framework in Swift, modeled on Astro.</p>

<p align="center">
  <a href="https://skerry-swift.github.io/">Website</a> ·
  <a href="https://skerry-swift.github.io/docs/">Introduction</a> ·
  <a href="https://github.com/Skerry-swift/skerry/discussions">Discussions</a>
</p>

> [!WARNING]
> Skerry is in early development. It has no release, its API changes without notice, and nobody outside the project has reviewed its security. Don't run a production site on it yet.

- **Zero JavaScript by default.** Every page works with JavaScript turned off; scripts only enhance it.
- **Checked by the compiler and the build.** Routes, links, forms and errors are Swift types, and the build fails on links to pages that do not exist, broken structured data and secrets in the HTML.
- **Static first.** Pages are built to plain HTML. Render on demand only where a page needs the request.

```swift
struct PostPage: PrerenderedPage {
    let post: Post

    var meta: PageMeta {
        PageMeta(title: post.title, description: post.summary)
    }

    var content: some HTML {
        Article {
            Heading(post.title)
            for paragraph in post.body { p { paragraph } }
            Link(to: .home) { "All posts" }   // a route that does not exist does not compile
        }
    }
}
```

## Try it

You need Swift 6.4 or later, on macOS 15 or later or on Linux.

```bash
git clone https://github.com/Skerry-swift/skerry.git
```

```bash
swift run --package-path skerry skerry new my-site --template landing
```

```bash
cd my-site && swift run skerry dev
```

Then open http://127.0.0.1:4321/. The other templates are `blog`, `docs` and `app`. [The guide](docs/README.md#getting-started) goes on from there.

## What works today

| Works | Planned |
| --- | --- |
| Typed routes, static builds, sitemaps, redirects, feeds, structured data, security headers | Content collections |
| Images (AVIF and WebP through libvips) and fonts | Client islands in WebAssembly |
| Forms and actions, sessions, spam checks, a JSON API with OpenAPI | Sharing code with Swift apps |
| Middleware, sign-in rules, file uploads, route caching, SQLite and Postgres | Guided deploys |

## In this repository

| Folder | What it is |
| --- | --- |
| [`Sources/`](Sources) | The framework and the `skerry` command |
| [`docs/`](docs) | The guide, and a record of how each part was built |
| [`Examples/`](Examples) | The sample site's pages, and a CI workflow for your own site |
| [`skerry-server/`](skerry-server) | The Hummingbird server, for pages rendered on demand |
| [`skerry-images/`](skerry-images) | Image encoding with libvips |
| [`skerry-database/`](skerry-database) | SQLite and Postgres |
| [`landing-page/`](landing-page) | The source of [skerry-swift.github.io](https://skerry-swift.github.io/), built with Skerry |
| [`DESIGN.md`](DESIGN.md) | The full design, built or not. It still uses the old name, swift-astro |
| [`benchmarks/`](benchmarks), [`schema-spike/`](schema-spike), [`wasm-size/`](wasm-size) | Measurements behind design decisions |

## Taking part

Ask questions and share ideas in [discussions](https://github.com/Skerry-swift/skerry/discussions), and report bugs in [issues](https://github.com/Skerry-swift/skerry/issues). See [CONTRIBUTING.md](CONTRIBUTING.md) before you write code, and [SECURITY.md](SECURITY.md) to report a vulnerability.

## License

Skerry is available under the [MIT License](LICENSE). Two things in this repository come from others and keep their own licenses:

- The Source Serif 4 fonts in the sample site: [SIL Open Font License 1.1](Examples/SampleSiteKit/Assets/Fonts/SourceSerif4-LICENSE.md).
- The schema.org vocabulary in `schema-spike/vocab`: [CC BY-SA 3.0](https://schema.org/docs/terms.html).

Skerry is not affiliated with Astro or Apple.
