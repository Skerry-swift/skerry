---
title: A database
searchTitle: "SQLite and Postgres in a Swift web app"
published: 2026-12-25
updated: 2026-12-25
description: Write SQL with values that can't become code, decode rows into structs and change the schema safely.
group: server
order: 3
---

Skerry talks to SQLite and Postgres. You write the SQL, and rows become your own structs.

## Turn it on

Add `Database` to the traits in `Package.swift`, and the `SkerryDatabase` product to the target. Then give the site its database:

```swift
site.database = Database(url: env.databaseURL, migrations: migrations)
```

`DATABASE_URL` looks like `postgres://user:password@host/name` or `sqlite:/var/data/site.sqlite`. Without one, development uses a file in `.skerry/` and production refuses to start.

## Create tables

Each change to the schema is a migration with a name:

```swift
let migrations = [
    Migration("0001-guestbook", """
        CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            signed_at TIMESTAMP NOT NULL
        )
        """),
```

In development they run by themselves. In production, run them when you deploy, before the new version starts:

```bash
swift run -c release MySite db migrate
```

Never edit one that has run. Add another.

## Read and write

`context.db` works in a page's `load` and in actions:

```swift
struct GuestbookEntry: Decodable, Sendable {
    let id: String
    let name: String
    let signedAt: Date
}
```

```swift
let entries = try await context.db.query(
    "SELECT id, name, signed_at FROM entries ORDER BY signed_at DESC LIMIT \(50)",
    as: GuestbookEntry.self
)
```

```swift
try await context.db.query("INSERT INTO entries (id, name, signed_at) VALUES (\(id), \(input.name), \(Date()))")
```

What you put in `\(…)` is sent apart from the SQL, so nothing a visitor types can change the statement. A column named `signed_at` fills a property named `signedAt`.

`first` returns one row or nil. Changes that belong together go in a transaction, and an error undoes them all:

```swift
try await db.transaction {
    guard let entry = try await db.first("SELECT id, name, signed_at FROM entries WHERE id = \(id)", as: GuestbookEntry.self) else {
        throw PageError.notFound
    }
    try await db.query("UPDATE entries SET name = \(name) WHERE id = \(entry.id)")
}
```

## In tests

`.temporary` is a new database in memory:

```swift
site.database = .temporary(migrations: migrations)
```
