---
title: Introduction
searchTitle: "Getting started with Skerry, a Swift web framework"
published: 2026-12-25
updated: 2026-12-30
description: Create a Skerry site from a template, run it while you edit, add a page and build it.
group: start
order: 1
---

Skerry is a web framework for Swift that turns Swift values into HTML. Pages are built ahead of time unless you ask for a server, and they ship no JavaScript unless a page needs some. This page goes from an empty folder to a finished site.

Skerry is a public preview. Nobody outside the project has reviewed its security, so don't run a production site on it yet.

## Create a site

You need Swift 6.4 or later, on macOS 15 or later or on Linux. Clone the release to get the tool that creates sites:

```bash
git clone --branch 0.2.1 --depth 1 https://github.com/Skerry-swift/skerry.git
swift run --package-path skerry skerry new my-site --template landing
```

Git may warn that `refs/tags/0.2.1 … is not a commit`. The clone is fine: the release tag is a signed tag that points to the commit.

The new site is a Swift package that gets Skerry from GitHub, so you can delete the clone afterwards. There are four templates:

| Template | What you get |
| --- | --- |
| `landing` | One page about a product, with a privacy page |
| `blog` | Posts in Markdown, with tags, drafts, a feed and an about page |
| `docs` | Pages for topics, with breadcrumbs |
| `app` | A page for an app, with support and privacy pages |

## Run it while you edit

```bash
cd my-site
swift run skerry dev
```

Open http://127.0.0.1:4321/ in a browser. The first run compiles Skerry, which takes 10 to 30 seconds. After that the page follows when you save: at once for the stylesheet and for Markdown, and after a few seconds for Swift. Stop it with Control-C.

## Add a page

Add a line to `Sources/MySite/routes.manifest`. Each line is a name and the shape of a URL:

```manifest
about     /about
```

Then write the page, in a new file `Sources/MySite/About.swift`:

```swift
import Skerry

struct AboutPage: PrerenderedPage {
    var meta: PageMeta {
        PageMeta(title: "About", description: "Who makes this site.")
    }

    var content: some HTML {
        Heading("About")
        p { "Ada Example writes about the harbor." }
        Link(to: .home) { "Back to the home page" }
    }

    static func routes(in site: Site<Route>) -> [Route] { [.about] }

    static func load(_ route: Route, in context: PrerenderContext<Route>) -> AboutPage {
        AboutPage()
    }
}
```

Last, tell the site about it in `Site.swift`: add `AboutPage.self` to `pages`, and a case to the `switch`:

```swift
case .about: AboutPage.self
```

If you forget the case, the site does not compile. The page is now at `/about/`, and `Link(to: .about)` links to it from anywhere.

## Build it

```bash
SITE_URL=https://www.example.com swift run skerry build
swift run skerry preview
```

`build` writes the finished site to `dist/`. `preview` serves that folder with the headers and redirects a host will use. [Deploying](/docs/deploying/) covers where to put it.

## Next

- [How a project is laid out](/docs/project/) says what each file is for.
- [Writing with Markdown](/docs/markdown/) turns a folder of files into a blog.
- [Adding a server](/docs/server/) is the start for search, forms, accounts and anything else that depends on the visitor.
