---
title: Live updates
searchTitle: "Live page updates in Swift with server-sent events"
published: 2026-12-25
updated: 2026-12-25
description: Update part of an open page when its data changes, without writing JavaScript.
group: server
order: 5
---

A guestbook is more fun when new names appear by themselves. Wrap the part that changes in `Live`, and name what it depends on. It needs [a server](/docs/server/) and the `SkerryLive` product.

## Name the data

A tag is a name for something that can change:

```swift
enum Tag: CacheTag { case guestbook }
```

## Mark the part that follows it

In the content of a page rendered on demand:

```swift
Live(Tag.guestbook) {
    ul {
        for entry in entries {
            li { "\(entry.name), "; Time(entry.signedAt) }
        }
    }
}
```

Turn it on for the site:

```swift
site.live = LiveUpdates()
```

## Say when it changed

In the action, after saving:

```swift
try await context.cache.invalidate(Tag.guestbook)
```

That's all. The server renders the page again and sends the new part to everyone who has it open. The same line drops copies the server [kept](/docs/server/#keeping-a-page-for-a-while) under that tag.

## Good to know

- The page is complete without JavaScript, and a reload shows the same thing. With it, a script of 1.3 KB listens for changes.
- Every update is checked like a new visit, so someone who lost access to a page gets no more of them.
- Only a page someone is looking at listens. A hidden tab catches up when it is shown again.
- Keep forms outside `Live`, since an update would replace what someone is typing. The build tells you if one is inside.
- Changes reach the pages connected to the same server. With several servers, the others are up to date when they next load.
