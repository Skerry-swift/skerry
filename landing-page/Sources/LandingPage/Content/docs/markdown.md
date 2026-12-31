---
title: Writing with Markdown
searchTitle: "Writing a Swift website in Markdown"
published: 2026-12-25
updated: 2026-12-25
description: Turn a folder of Markdown files into a blog, with typed frontmatter and checked links.
group: pages
order: 3
---

A collection is a folder of Markdown files that share a set of properties. The quickest start is the blog template, which has everything on this page in place:

```bash
swift run --package-path skerry skerry new my-blog --template blog
```

## Add it to a site

In `Package.swift`, turn on the `Content` trait, then add the product and the folder to the site's target:

<!-- unchecked: part of a manifest -->
```swift
.package(url: "https://github.com/Skerry-swift/skerry.git", .upToNextMinor(from: "0.2.1"), traits: ["Content"]),
```

<!-- unchecked: part of a manifest -->
```swift
dependencies: [
    .product(name: "Skerry", package: "skerry"),
    .product(name: "SkerryContent", package: "skerry"),
],
exclude: ["routes.manifest"],
resources: [.copy("Public"), .copy("Content")],
```

## Write a file

`Content/posts/hello-world.md` starts with its properties, between two lines of dashes:

```markdown
---
title: Hello, world
summary: Why this site exists.
date: 2026-10-14
tags: [news]
---

The first post. Read [about the author](/about/) or the [second one](/posts/second-post/#the-tide).
```

A struct says which properties there are. An optional one can be left out:

```swift
struct Post: Decodable, Sendable {
    let title: String
    let summary: String
    let date: Date
    var tags: [String]?
}

let posts = Collection<Post>(loader: .files("posts/*.md", in: .module))
```

A missing property, a misspelled one or a date that isn't one fails the build, with the file and the line.

## Show it

Each entry has an `id`, which is the file's name without `.md`. `post.title` reads a property, and `post.body` is the text, which goes into the page like any element:

```swift
var content: some HTML {
    Breadcrumbs()
    Article {
        Heading(post.title)
        p { Time(post.date) }
        // …
        post.body
        // …
    }
}

static func routes(in site: Site<Route>) async throws -> [Route] {
    try await posts.entries().map { .post(slug: $0.id) }
}

static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> PostPage {
    guard case .post(let slug) = route else { throw PageError.notFound }
    return PostPage(post: try await posts.entry(slug))
}
```

Entries come in the order of their names. For the newest first, sort them:

```swift
func newestPosts() async throws -> [Entry<Post>] {
    try await posts.entries().sorted { $0.date > $1.date }
}
```

## What you can write

CommonMark with GitHub's tables, strikethrough, task lists and bare links. A few things differ from other tools:

- **Headings fit the page.** `##` becomes one level below the heading around it. Each gets an `id` from its text.
- **Links are checked.** `/about/` has to be a page of the site, and `/posts/second-post/#the-tide` a heading on it.
- **HTML is an error.** Put it in the page's Swift instead. Comments are fine, and are left out of the page.
- **Images need a description**, and you decide what one becomes. See [Images and fonts](/docs/images/).

## A table of contents

`post.body.headings` lists the headings:

```swift
struct Contents: HTML {
    let post: Entry<Post>

    var body: some HTML {
        ul {
            for heading in post.body.headings where heading.depth == 1 {
                li { Link(to: .post(slug: post.id), fragment: Fragment(heading.id)) { heading.text } }
            }
        }
    }
}
```

## Color in code

Code in a block that names its language gets its keywords, strings and comments marked during the build. Skerry knows `swift`, `bash`, `json`, `yaml`, `html`, `xml`, `css` and `sql`. Give the marks colors in your stylesheet:

```css
.tok-keyword { color: #ad3da4; }
.tok-type { color: #3e8087; }
.tok-string { color: #c41a16; }
.tok-comment { color: #5d6c79; }
.tok-number { color: #1c00cf; }
.tok-property { color: #326d74; }
```
