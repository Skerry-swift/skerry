---
title: Deploying
searchTitle: "Deploying a Swift website: Cloudflare, Netlify, GitHub Pages"
published: 2026-12-25
updated: 2026-12-30
description: Publish a static site to any host, or run one with a server.
group: ship
order: 2
---

## A static site

```bash
SITE_URL=https://www.example.com swift run skerry build
```

`dist/` is the whole site: a file for each page, hashed assets, `sitemap.xml` and `robots.txt`. Upload it to any host for static files.

**Cloudflare Pages and Netlify** also read the `_headers` and `_redirects` files in it, which carry the security headers, the caching rules and the redirects. Their build machines have no Swift, so build the site on your Mac or in GitHub Actions and upload the folder.

**GitHub Pages** reads neither file. Pass `staticHeaders: .metaFallback` to the site, which puts the security policy into each page and turns redirects into small pages. The build lists the headers that can't be set this way. For a project site, set `SITE_URL` with its path, such as `https://you.github.io/my-repo`.

## In GitHub Actions

[This workflow](https://github.com/Skerry-swift/skerry/blob/main/Examples/CI/github-actions.yml) builds a site in the `swift:6.4` container and keeps the compiled packages between runs. Change the product's name at the top, and add your host's upload step at the end. For GitHub Pages, uncomment the job at the bottom.

## A site with a server

Build the pages, then start the server next to them:

```bash
SKERRY_STAGE=production swift run -c release MySite build
```

```bash
SKERRY_STAGE=production swift run -c release MySite serve --host 0.0.0.0 --port 8080
```

The server sends the built pages from `dist/` and renders the others. It needs:

- `SESSION_KEY`, at least 32 characters, if the site has forms,
- `DATABASE_URL`, if it has a database, and `MySite db migrate` before a new version starts,
- `SITE_URL`, as for the build.

Put it behind something that handles HTTPS, such as Caddy, nginx or your host's own proxy. Tell the site how many of them there are:

```swift
site.trustedProxies = 1
```

Without it, every visitor seems to have the proxy's address, and they all share one rate limit for forms.

## Before you go live

- `swift run skerry preview` shows a static site as Cloudflare Pages and Netlify will serve it.
- Check that `SITE_URL` is the real address. It is in the sitemap, in feeds and in link previews.
- Keep a test copy out of search results with [`SKERRY_STAGE=staging`](/docs/metadata/#sitemap-and-robotstxt).
