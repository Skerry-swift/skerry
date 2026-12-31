---
title: Search engines and feeds
searchTitle: "SEO, structured data and feeds in a Swift website"
published: 2026-12-25
updated: 2026-12-25
description: Titles, structured data, sitemaps, breadcrumbs and an Atom feed, from what the site already knows.
group: pages
order: 5
---

Every page has a `meta`, with a title and a description. From it Skerry writes the `<title>`, the canonical address, the tags that link previews read and the structured data search engines read.

```swift
var meta: PageMeta {
    PageMeta(
        title: post.title,
        description: post.summary,
        schema: .article(headline: post.title, published: post.date)
    )
    .breadcrumbs()
}
```

- `schema` says what kind of page it is. Leave it out for an ordinary one.
- `.breadcrumbs()` adds the trail to the structured data, and `Breadcrumbs()` in the content shows it. The trail follows the URLs and uses the pages' own titles.
- `noindex: true` keeps a page out of search results and the sitemap.

## Sitemap and robots.txt

The build writes both. The sitemap lists every page that can be indexed, with its address from `SITE_URL`.

A copy for testing should stay out of search results. Set `SKERRY_STAGE` when you build it:

```bash
SKERRY_STAGE=staging SITE_URL=https://staging.example.com swift run skerry build
```

Pages then ask search engines not to index them. That doesn't keep people out, so put a private copy behind a password.

## A feed

Add one to the site's `generatedFiles`:

```swift
generatedFiles: [
    .feed(items: { _ in
        try await posts.entries().map {
            FeedItem(route: .post(slug: $0.id), title: $0.title, summary: $0.summary, published: $0.date)
        }
    }),
],
```

This writes an Atom feed to `/feed.xml`, newest first, and every page tells feed readers where it is. `.feed("/feed.rss.xml", format: .rss, items: …)` writes RSS, and `format: .json` writes JSON Feed.

`.text("/humans.txt") { … }` and `.json("/posts.json") { … }` write other files the same way.
