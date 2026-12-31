---
title: Routes and links
searchTitle: "Typed routes and links the Swift compiler checks"
published: 2026-12-25
updated: 2026-12-25
description: Name every URL once in routes.manifest, link to pages by name, and keep old addresses working.
group: pages
order: 2
---

`routes.manifest` lists the site's URLs. The build turns it into `enum Route`, so a link to a page that does not exist does not compile.

```manifest
enum Route

# case    shape
home      /
about     /about
post      /posts/:slug
archive   /archive/:year:Int
search    /search?q=:query&page=:page:Int=1
```

| In the manifest | In Swift |
| --- | --- |
| `/about` | `.about` |
| `/posts/:slug` | `.post(slug: "hello-world")` |
| `/archive/:year:Int` | `.archive(year: 2026)` |
| `?q=:query` | `query: String?`, left out of the URL when it is nil |
| `&page=:page:Int=1` | `page: Int = 1`, left out of the URL when it is 1 |

URLs end in a slash: `.about` is at `/about/`, and `/about` redirects there. Only pages [rendered by a server](/docs/server/) can have a `?` part.

## Links

```swift
Link(to: .about) { "About" }
Link(to: .post(slug: "hello-world")) { "The first post" }
Link(to: .search(query: "tides", page: 2)) { "More about tides" }
```

The build also checks that a page exists for the route, so a link to a post that was deleted fails it. Links to other sites use `ExternalLink`:

```swift
ExternalLink("https://www.swift.org") { "Swift" }
```

## Links to a heading

Give the page an enum of its headings, and use a case as the heading's `id`:

```swift
enum Anchors: String, PageAnchor { case discuss }
```

```swift
Heading("Discuss this post", id: Anchors.discuss)
```

Another page can then link straight to it:

```swift
Link(to: .post(slug: "hello-world"), fragment: PostPage.Anchors.discuss) { "Discuss it" }
```

## A page for many URLs

`routes(in:)` returns every route the page is built for, and `load` finds the content for one. This makes a page for each year that has posts:

```swift
static func routes(in site: Site<Route>) async throws -> [Route] {
    Set(try await posts.entries().map(year)).map { .archive(year: $0) }
}

static func load(_ route: Route, in context: PrerenderContext<Route>) async throws -> ArchivePage {
    guard case .archive(let year) = route else { throw PageError.notFound }
    return ArchivePage(year: year, entries: try await newestPosts().filter { Self.year(of: $0) == year })
}
```

## When a URL changes

Say where the old address went, in an extension of `Route`:

```swift
extension Route {
    public static let history: [RouteChange] = [
        .renamed(from: "/blog/:slug") { .post(slug: $0["slug"]) },
        .removed("/team", redirectTo: .about),
    ]
}
```

Old links then redirect for good. If you build into the same `dist/` folder as last time, the build compares the two sitemaps and warns about addresses that disappeared without an entry here.

## Other redirects

Short links and addresses that never were pages go in the site's `redirects`:

```swift
redirects: [
    .temporary("/latest", to: .home),
    .external("/chat", to: "https://chat.example.com/invite"),
],
```
