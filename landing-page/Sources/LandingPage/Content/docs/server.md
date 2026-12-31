---
title: Adding a server
searchTitle: "Adding a Hummingbird server to a Swift website"
published: 2026-12-25
updated: 2026-12-25
description: Render some pages for each visitor, read settings and secrets, and keep the rest of the site static.
group: server
order: 1
---

A page that depends on the visitor, such as search results, is rendered when someone asks for it. That needs a server. Every other page is still built ahead of time.

## Turn it on

In `Package.swift`, turn on the `Server` trait and add its product to the site's target:

<!-- unchecked: part of a manifest -->
```swift
.package(url: "https://github.com/Skerry-swift/skerry.git", .upToNextMinor(from: "0.2.1"), traits: ["Server"]),
```

<!-- unchecked: part of a manifest -->
```swift
.product(name: "SkerryServer", package: "skerry"),
```

A site that uses several traits lists them all: `traits: ["Server", "Database", "Content"]`.

In `main.swift`, import `SkerryServer` and use `ServerCommand` instead of `SiteCommand`:

```swift
exit(await ServerCommand.run(site))
```

`swift run skerry dev` works as before.

## A page rendered on demand

Conform to `OnDemandPage` instead of `PrerenderedPage`. There is no `routes(in:)`, and `load` can read the request:

```swift
struct SearchPage: OnDemandPage {
    let query: String
    let results: [Entry<Post>]

    var meta: PageMeta {
        PageMeta(title: "Search", description: "Search Harbor Notes.", noindex: true)
    }

    var content: some HTML {
        Heading("Search")
        GetForm(to: Route.search(query: nil)) {
            Field("Search posts", name: "q", kind: .search, value: query)
            SubmitButton("Search")
        }
        for post in results {
            p { Link(to: .post(slug: post.id)) { post.title } }
        }
    }

    static func load(_ route: Route, in context: RequestContext<Route>) async throws -> SearchPage {
        guard case .search(let query, _) = route else { throw PageError.notFound }
        guard let query, !query.isEmpty else { return SearchPage(query: "", results: []) }
        let results = try await newestPosts().filter { $0.title.localizedCaseInsensitiveContains(query) }
        return SearchPage(query: query, results: results)
    }
}
```

`?q=` comes from the route, already typed. `context.request` has the headers and cookies.

## Settings and secrets

Read the environment once, when the server starts:

```swift
struct AppEnv: EnvConfig {
    let siteURL: String
    let sessionKey: Secret?
    let databaseURL: Secret?
    let appKey: Secret?

    init(from env: EnvReader) throws {
        siteURL = try env.url("SITE_URL", default: "https://example.com")
        sessionKey = try env.optionalSecret("SESSION_KEY")
        databaseURL = try env.optionalSecret("DATABASE_URL")
        appKey = try env.optionalSecret("APP_KEY")
    }
}
```

```swift
let env = Env.loadOrExit(AppEnv.self)
var site = makeSite(url: env.siteURL)
site.sessionKey = env.sessionKey
exit(await ServerCommand.run(site))
```

A value that is missing or malformed stops the server at once, with a list of everything that is wrong. A `Secret` can't be put in a page: it isn't text, and Skerry refuses to send a page that contains its value.

## Keeping a page for a while

If the same page suits everyone, the server can keep it instead of rendering it each time. In `load`:

<!-- unchecked: this site invalidates its pages instead; see Live updates -->
```swift
context.cache.set(maxAge: .minutes(5), staleWhileRevalidate: .hours(1))
```

A page that reads a cookie, a header or the session, or that holds a form, is never kept, whatever you ask for. One visitor's page can't reach another.

## Next

- [Forms](/docs/forms/) take what a visitor types.
- [A database](/docs/database/) keeps it.
- [Deploying](/docs/deploying/) covers running the server.
