#!/usr/bin/env python3
"""Compares the two builds' dist/ folders: file sets, page counts, sizes, and each HTML
page's element structure (tags, attributes, text), ignoring hashed asset names and
whitespace between tags.

    python3 compare_outputs.py swift-site/dist astro-site/dist
"""
import collections
import html.parser
import json
import os
import re
import sys

HASHED = re.compile(r"/_(?:astro|skerry)/[^\"' ]+")
IGNORE_HEADING_IDS = "--strict" not in sys.argv


class Shape(html.parser.HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.items = []

    def handle_starttag(self, tag, attrs):
        norm = []
        for k, v in attrs:
            v = v or ""
            if k == "href" and ("/_astro/" in v or "/_skerry/" in v) or k == "href" and v == "/favicon.svg":
                v = "<asset>"
            if k in ("integrity", "crossorigin"):
                continue  # Skerry adds SRI to its stylesheet; Astro does not
            if k == "id" and tag in ("h2", "h3", "h4", "h5", "h6") and IGNORE_HEADING_IDS:
                continue  # Astro slugs Markdown headings; cmark-gfm does not
            norm.append((k, v))
        self.items.append(("<", tag, tuple(sorted(norm))))

    def handle_endtag(self, tag):
        self.items.append((">", tag))

    def handle_data(self, data):
        text = " ".join(data.split())
        if text:
            self.items.append(("t", text))


def shape(path):
    p = Shape()
    with open(path, encoding="utf-8") as f:
        p.feed(f.read())
    items = p.items
    # The JSON-LD block: compare parsed JSON, not its byte form.
    out = []
    for i, it in enumerate(items):
        if it[0] == "t" and i > 0 and items[i - 1][:2] == ("<", "script"):
            try:
                out.append(("json", json.dumps(json.loads(it[1]), sort_keys=True)))
                continue
            except ValueError:
                pass
        out.append(it)
    # Astro injects its stylesheet <link>; Skerry writes it too. Drop both so link
    # order in <head> does not count as a difference.
    return [it for it in out if not (it[0] == "<" and it[1] == "link" and ("rel", "stylesheet") in it[2])]


def files(root):
    result = set()
    for dirpath, _, names in os.walk(root):
        for n in names:
            result.add(os.path.relpath(os.path.join(dirpath, n), root))
    return result


def size(root):
    return sum(os.path.getsize(os.path.join(root, f)) for f in files(root))


def main(a, b):
    fa, fb = files(a), files(b)
    html_a = {f for f in fa if f.endswith(".html")}
    html_b = {f for f in fb if f.endswith(".html")}
    print(f"{a}: {len(fa)} files, {len(html_a)} HTML, {size(a) / 1e6:.1f} MB")
    print(f"{b}: {len(fb)} files, {len(html_b)} HTML, {size(b) / 1e6:.1f} MB")
    print("only in first:", sorted(f for f in fa - fb if not HASHED.search("/" + f)))
    print("only in second:", sorted(f for f in fb - fa if not HASHED.search("/" + f)))

    same = 0
    diffs = collections.Counter()
    example = {}
    for f in sorted(html_a & html_b):
        sa, sb = shape(os.path.join(a, f)), shape(os.path.join(b, f))
        if sa == sb:
            same += 1
            continue
        # First differing item, as a category.
        for x, y in zip(sa + [None] * len(sb), sb + [None] * len(sa)):
            if x != y:
                key = f"{x[:2] if x else None} vs {y[:2] if y else None}"
                diffs[key] += 1
                example.setdefault(key, (f, x, y))
                break
    print(f"HTML pages with identical structure: {same} of {len(html_a & html_b)}")
    for key, n in diffs.most_common(10):
        f, x, y = example[key]
        print(f"  {n} pages differ first at {key}; e.g. {f}:\n    {str(x)[:200]}\n    {str(y)[:200]}")

    for name in ("sitemap.xml", "robots.txt"):
        if name in fa and name in fb:
            with open(os.path.join(a, name)) as x, open(os.path.join(b, name)) as y:
                print(f"{name}: {'identical' if x.read() == y.read() else 'different'}")


if __name__ == "__main__":
    main(*[a for a in sys.argv[1:] if not a.startswith("--")][:2])
