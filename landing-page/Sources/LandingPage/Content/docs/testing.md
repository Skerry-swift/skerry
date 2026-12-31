---
title: Checks and tests
searchTitle: "Testing a Swift website: links, accessibility and headers"
published: 2026-12-25
updated: 2026-12-25
description: What the build refuses to publish, and how to test pages, headers and structured data.
group: ship
order: 1
---

## What the build checks

A build stops, and lists everything it found, when:

- a link goes to a page or a heading that isn't there,
- a Markdown file has a mistake in its properties,
- a page contains a secret,
- a page has an inline style or loads an image from a site the security policy doesn't allow,
- structured data is broken,
- a redirect loops or hides a page,
- a page is heavier than its budget.

It warns about addresses that were in the last sitemap and are gone.

## Tests that come with a site

Every template has a test that renders all pages:

```bash
swift test
```

`checkEveryRoute` finds the same problems as a build, and returns the HTML of each page:

```swift
let check = try await checkEveryRoute(site)
```

Pages rendered on demand depend on a request, so render those yourself:

```swift
#expect(try await render(Route.search(query: "second"), in: site).contains("A second post"))
```

Both are in `SkerryTesting`, along with `SchemaOrgValidator` for structured data and `expectHeaders` for security headers.

## Budgets

By default a page may have, after compression, 60 KB of HTML, 30 KB of CSS and 500 KB of images at the top, and no JavaScript beyond Skerry's own. The build prints what each page weighs. To change the limits, pass `budgets:` to the site.
