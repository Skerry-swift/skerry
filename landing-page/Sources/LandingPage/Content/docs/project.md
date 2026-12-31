---
title: How a project is laid out
searchTitle: "How a Skerry project is laid out"
published: 2026-12-25
updated: 2026-12-25
description: What each file in a Skerry site is for, and the commands you use every day.
group: start
order: 2
---

A site is an ordinary Swift package with one executable target.

| File | What it is |
| --- | --- |
| `Package.swift` | The package, its Skerry version and which parts of Skerry it uses |
| `Sources/MySite/routes.manifest` | Every URL of the site, one per line |
| `Sources/MySite/Site.swift` | The site's name, address and pages |
| `Sources/MySite/Layout.swift` | The header and footer around every page |
| `Sources/MySite/main.swift` | Starts the site's commands |
| `Sources/MySite/Public/` | Files served as they are: the stylesheet, the icon |
| `Sources/MySite/Content/` | Markdown files, if the site has them |
| `Sources/MySite/Assets/` | Images and fonts, if the site has them |
| `Tests/MySiteTests/` | Checks that every page renders |

## The site

`Site.swift` ties the pages together. The `switch` says which page renders each route, and it has to cover them all:

```swift
func makeSite(url: String) -> Site<Route> {
    Site(
        name: "Harbor Notes",
        url: url,
        description: "Notes from the harbor.",
        language: "en",
        publisher: .person(Person(name: "Ada Example", url: "/about/")),
        // …
        page: { route in
            switch route {
            case .home: HomePage.self
            case .about: AboutPage.self
            // …
            }
        },
        layout: SiteChrome(),
        notFound: NotFoundPage(),
        stylesheets: [.stylesCss],
        favicon: .faviconSvg,
        assets: PublicAsset.all,
```

## Commands

Run these in the site's folder:

| Command | What it does |
| --- | --- |
| `swift run skerry dev` | Serves the site at http://127.0.0.1:4321/ and follows your edits |
| `swift run skerry build` | Writes the finished site to `dist/` |
| `swift run skerry preview` | Serves `dist/` the way Cloudflare Pages and Netlify do |
| `swift test` | Runs the site's tests |

`SITE_URL` sets the site's address for a build. Links in the sitemap and in search results use it.

## Updating Skerry

A site stays on the version in `Package.resolved` until you run:

```bash
swift package update
```

Before version 1.0, a new minor version such as 0.3 can change how things are written. New sites therefore only accept small updates, such as 0.2.2. To move to a new minor version, read the [changelog](https://github.com/Skerry-swift/skerry/blob/main/CHANGELOG.md) and change the number in `Package.swift` yourself.
