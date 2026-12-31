---
title: Pages and layout
searchTitle: "Building pages and layouts in Swift"
published: 2026-12-25
updated: 2026-12-25
description: How to write a page's content in Swift, share parts between pages and lay them out without inline styles.
group: pages
order: 1
---

A page is a struct with four members:

- `meta` is its title and description,
- `content` is what it shows,
- `routes(in:)` lists the URLs it is built for,
- `load` makes the page for one of them.

`load` can be `async` and can throw, so it is the place to read a file or call an API. The values it finds go into the struct's properties, and `content` only shows them.

## Content

Elements are written like SwiftUI views:

```swift
var content: some HTML {
    Heading("Harbor Notes")
    for post in posts {
        Article {
            Heading { Link(to: .post(slug: post.id)) { post.title } }
            p { Time(post.date) }
            p { post.summary }
        }
    }
}
```

- **Text is always escaped.** A title with `<` in it shows as `<`.
- **Headings have no level.** `Heading` is an `h1` at the top of the page and goes one level down inside each `Section` or `Article`, so the outline is right wherever you use a part.
- **HTML's rules are types.** A `li` outside a list and an image without a description don't compile.

A part you use more than once is a struct with a `body`:

```swift
struct Topics: HTML {
    var body: some HTML {
        Section {
            Heading("Topics")
            Grid(columns: .adaptive(minimum: .rem(16)), spacing: 24) {
                Article(.class("card")) { Heading("Tides"); p { "When to go out." } }
                Article(.class("card")) { Heading("Boats"); p { "What to go out in." } }
            }
        }
        .padding(.all, .rem(2))
    }
}
```

## The layout around every page

The site's layout holds the header and footer:

```swift
struct SiteChrome: SiteLayout {
    var pageHeader: some HTML {
        header(.class("site-header")) {
            Stack(.horizontal, alignment: .center, spacing: 16) {
                Link(to: .home) { "Harbor Notes" }
                Spacer()
                Nav(label: "Main") {
                    ul {
                        li { Link(to: .about) { "About" } }
                        li { Link(to: .guestbook) { "Guestbook" } }
                    }
                }
            }
            .collapse(below: .rem(30))
            .frame(maxWidth: .rem(64))
        }
    }

    var pageFooter: some HTML {
        footer { p { "© 2026 Ada Example" } }
    }
}
```

Skerry adds the rest: the `main` element, a link that skips to it, and `aria-current` on links to the page you are on.

## Stacks and grids

`Stack`, `Spacer`, `Grid`, `Overlay` and `ScrollView` write flexbox and grid CSS for you, along with `.frame`, `.padding` and `.collapse(below:)`. A number is in pixels. `.rem(2)` follows the reader's font size. The rules go into a small stylesheet that holds only what the page uses, and your own CSS wins over them.

## Your own CSS

Write `Public/styles.css` as usual and put classes on elements with `.class("card")`. Components such as `Link` take them through `.attributes(.class("card"))`.

A `style` attribute or a `<style>` element fails the build. Every page has a security policy that makes browsers ignore them, so they would only seem to work.

## Files in Public

Each file in `Public/` becomes a name in Swift: `styles.css` is `.stylesCss` and `favicon.svg` is `.faviconSvg`. The file gets its content's hash in its URL, so browsers can keep it for a year and still see a change at once.
