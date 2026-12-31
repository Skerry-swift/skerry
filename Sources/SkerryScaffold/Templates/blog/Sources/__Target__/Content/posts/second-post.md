---
title: How to write a post
summary: Posts are Markdown files. This one shows what they can hold.
date: 2026-10-21
updated: 2026-10-23
tags: [News, Writing]
cover: covers/writing.svg
coverAlt: "Lines of text on a page"
---

Each post is a Markdown file in `Content/posts/`. The file's name becomes its address: this one is `/posts/second-post/`.

## The lines at the top

| Line | What it does |
| --- | --- |
| `title`, `summary`, `date` | Every post has these. |
| `updated` | Shows a second date, and tells feed readers and search engines. |
| `tags` | A list such as `[News, Writing]`. Each tag gets a page. |
| `cover`, `coverAlt` | A 1200×630 picture in `Public/` and what it shows. A `.jpg` or `.png` also appears in link previews. |
| `draft` | `true` keeps the post out of the built site. `skerry dev` still shows it. |

They fill the `Post` type in `Posts.swift`. A missing title or a mistyped date fails the build and names the line.

## The text

Links to other pages must work. This one goes to [the first post](/posts/hello-world/); renaming that file without changing the link is an error. Headings get an `id`, so you can also [link to a part of a page](#the-lines-at-the-top).

> Quotes look like this.

Name a code block's language and it gets its colors while the site is built:

```swift
let tide = "high"  // no JavaScript needed
```
