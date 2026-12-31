<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/Skerry-swift/skerry/main/brand/skerry-mark-dark.svg">
    <img src="https://raw.githubusercontent.com/Skerry-swift/skerry/main/brand/skerry-mark.svg" alt="Skerry: a rock and its reflection forming an S" width="160">
  </picture>
</p>

<h1 align="center">Skerry</h1>

<p align="center">An HTML-first web framework in Swift, modeled on Astro.</p>

<p align="center">
  <a href="https://swiftpackageindex.com/Skerry-swift/skerry"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FSkerry-swift%2Fskerry%2Fbadge%3Ftype%3Dswift-versions" alt="Swift versions Skerry builds with"></a>
  <a href="https://swiftpackageindex.com/Skerry-swift/skerry"><img src="https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FSkerry-swift%2Fskerry%2Fbadge%3Ftype%3Dplatforms" alt="Platforms Skerry builds on"></a>
</p>

<p align="center">
  <a href="https://skerry-swift.github.io/">Website</a> ·
  <a href="https://skerry-swift.github.io/docs/">Documentation</a> ·
  <a href="https://skerry-swift.github.io/blog/">Blog</a> ·
  <a href="https://github.com/Skerry-swift/skerry/discussions">Discussions</a>
</p>

> [!WARNING]
> Skerry is an early preview. Its API can change with every 0.x version, and nobody outside the project has reviewed its security. Don't run a production site on it yet. [What's in 0.2.1](CHANGELOG.md)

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
git clone --branch 0.2.1 --depth 1 https://github.com/Skerry-swift/skerry.git
```

Git may warn that `refs/tags/0.2.1 … is not a commit`. The clone is fine: the release tag is a signed tag that points to the commit.

```bash
swift run --package-path skerry skerry new my-site --template landing
```

```bash
cd my-site && swift run skerry dev
```

Then open http://127.0.0.1:4321/. The other templates are `blog`, `docs` and `app`. [The documentation](https://skerry-swift.github.io/docs/) goes on from there.

## What works today

| Works | Planned |
| --- | --- |
| Typed routes, static builds, sitemaps, redirects, feeds, structured data, security headers | Client islands in WebAssembly |
| Markdown content with typed frontmatter | Sharing code with Swift apps |
| Images (AVIF and WebP through libvips) and fonts | Guided deploys |
| Forms and actions, sessions, spam checks, a JSON API with OpenAPI | |
| Middleware, sign-in rules, file uploads, route caching, SQLite and Postgres | |
| Live updates to open pages over server-sent events | |

## In this repository

| Folder | What it is |
| --- | --- |
| [`Sources/`](Sources) | The framework, with the server, databases and Markdown content behind the `Server`, `Database` and `Content` traits, and the `skerry` command |
| [`docs/`](docs) | A record of how each part was built, with every detail. The documentation itself is on [the website](https://skerry-swift.github.io/docs/), from [these files](landing-page/Sources/LandingPage/Content/docs) |
| [`Examples/`](Examples) | The sample site, and a CI workflow for your own site |
| [`landing-page/`](landing-page) | The source of [skerry-swift.github.io](https://skerry-swift.github.io/), built with Skerry |
| [`DESIGN.md`](DESIGN.md) | The full design, built or not |
| [`benchmarks/`](benchmarks), [`schema-spike/`](schema-spike), [`wasm-size/`](wasm-size) | Measurements behind design decisions |

Image encoding with libvips is in a repository of its own, [skerry-images](https://github.com/Skerry-swift/skerry-images).

## Taking part

Ask questions and share ideas in [discussions](https://github.com/Skerry-swift/skerry/discussions), and report bugs in [issues](https://github.com/Skerry-swift/skerry/issues). See [CONTRIBUTING.md](CONTRIBUTING.md) before you write code, and [SECURITY.md](SECURITY.md) to report a vulnerability.

## License

Skerry is available under the [MIT License](LICENSE). Two things in this repository come from others and keep their own licenses:

- The Source Serif 4 fonts in the sample site: [SIL Open Font License 1.1](Examples/SampleSiteKit/Assets/Fonts/SourceSerif4-LICENSE.md).
- The schema.org vocabulary in `schema-spike/vocab`: [CC BY-SA 3.0](https://schema.org/docs/terms.html).

Skerry is not affiliated with Astro or Apple.
