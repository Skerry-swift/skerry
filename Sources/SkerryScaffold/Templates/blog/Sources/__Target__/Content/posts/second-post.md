---
title: What I learned this week
summary: A short post to show how posts, dates and links work.
date: 2026-10-21
---

Each post is a Markdown file in `Content/posts/`. The file's name becomes its address: this one is `/posts/second-post/`.

## What the build checks

- The lines at the top fill the `Post` type in `Posts.swift`. A missing title or a mistyped date fails the build and names the line.
- Links to other pages must work. This one goes to [the first post](/posts/hello-world/); renaming that file without changing the link is an error.

Headings get an `id`, so you can [link to a part of a page](#what-the-build-checks).
