#!/usr/bin/env python3
"""Writes the benchmark corpus: N Markdown posts with frontmatter, from a fixed seed.

    python3 generate_posts.py [--count 5000] [--seed 20261016] [--out content/posts]

Both benchmark sites read the same files. Standard library only, so the output depends
only on the Python version's `random` module (Mersenne Twister, stable across 3.x).
"""
import argparse
import datetime
import os
import random
import shutil

WORDS = (
    "swift compiler route page build static render server client island markup html css "
    "type value protocol struct enum case switch closure async await actor task cache "
    "header request response stream buffer string array dictionary module package target "
    "plugin manifest sitemap crawler index search query parameter slug date summary tag "
    "layout component template content collection loader frontmatter heading paragraph "
    "list code block link image font budget weight bytes latency throughput memory disk "
    "file directory path origin deploy host edge region container binary toolchain linker "
    "the a an of to in on for with by from and or but not is are was were be been has have "
    "it this that these those we you they our your their when where while because so then "
    "fast slow small large simple careful correct safe clear quick steady early late new old"
).split()

TAGS = [
    "swift", "web", "performance", "routing", "html", "css", "security", "testing",
    "tooling", "accessibility", "servers", "static-sites", "markdown", "seo", "caching",
    "deployment", "concurrency", "design", "javascript", "wasm",
]

LANGS = {
    "swift": [
        "struct {T}: Sendable {{\n    let {a}: String\n    var {b}: Int = {n}\n}}",
        "func {a}(_ {b}: [{T}]) async throws -> Int {{\n    try await {b}.reduce(0) {{ $0 + $1.{a}.count }}\n}}",
        "enum {T} {{\n    case {a}\n    case {b}(Int)\n}}\n\nlet value: {T} = .{b}({n})",
    ],
    "js": [
        "export function {a}({b}) {{\n  return {b}.map((x) => x * {n});\n}}",
        "const {a} = await fetch(\"/api/{b}\");\nconsole.log({a}.status, {n});",
    ],
    "bash": [
        "swift build -c release\n./.build/release/{T} --{a} {n}",
        "npm run build -- --{a}\ndu -sh dist/{b}",
    ],
}


def words(rng, lo, hi):
    return [rng.choice(WORDS) for _ in range(rng.randint(lo, hi))]


def sentence(rng):
    w = words(rng, 8, 20)
    i = rng.randrange(len(w))
    roll = rng.random()
    if roll < 0.15:
        w[i] = f"`{w[i]}`"
    elif roll < 0.25:
        w[i] = f"**{w[i]}**"
    elif roll < 0.32:
        w[i] = f"*{w[i]}*"
    elif roll < 0.38:
        w[i] = f"[{w[i]}](https://example.com/{w[i]})"
    s = " ".join(w)
    return s[0].upper() + s[1:] + "."


def paragraph(rng):
    return " ".join(sentence(rng) for _ in range(rng.randint(2, 6)))


def code_block(rng):
    lang = rng.choice(list(LANGS))
    tmpl = rng.choice(LANGS[lang])
    body = tmpl.format(
        T=rng.choice(WORDS).capitalize() + rng.choice(WORDS).capitalize(),
        a=rng.choice(WORDS) + "Value",
        b=rng.choice(WORDS) + "s",
        n=rng.randint(1, 999),
    )
    return f"```{lang}\n{body}\n```"


def bullet_list(rng, ordered):
    items = []
    for i in range(rng.randint(3, 6)):
        text = " ".join(words(rng, 4, 12))
        items.append(f"{i + 1}. {text}" if ordered else f"- {text}")
    return "\n".join(items)


def body(rng, target_words):
    blocks = []
    count = 0
    section = 0
    while count < target_words:
        if section == 0 or rng.random() < 0.18:
            section += 1
            level = "##" if section == 1 or rng.random() < 0.6 else "###"
            title = " ".join(words(rng, 2, 6)).capitalize()
            blocks.append(f"{level} {title}")
        roll = rng.random()
        if roll < 0.62:
            block = paragraph(rng)
        elif roll < 0.78:
            block = bullet_list(rng, ordered=rng.random() < 0.35)
        elif roll < 0.92:
            block = code_block(rng)
        else:
            block = "> " + sentence(rng)
        blocks.append(block)
        count += len(block.split())
    return "\n\n".join(blocks), count


def yaml_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--count", type=int, default=5000)
    ap.add_argument("--seed", type=int, default=20261016)
    ap.add_argument("--out", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "content", "posts"))
    args = ap.parse_args()

    rng = random.Random(args.seed)
    if os.path.isdir(args.out):
        shutil.rmtree(args.out)
    os.makedirs(args.out)

    start = datetime.datetime(2015, 1, 1, 9, 0, tzinfo=datetime.timezone.utc)
    total_words = 0
    for i in range(args.count):
        title_words = words(rng, 3, 8)
        title = " ".join(title_words).capitalize()
        slug = f"{i + 1:04d}-" + "-".join(title_words[:5])
        date = start + datetime.timedelta(hours=rng.randint(0, 11 * 365 * 24))
        tags = sorted(rng.sample(TAGS, rng.randint(1, 4)))
        summary = " ".join(words(rng, 10, 22)).capitalize() + "."
        text, n = body(rng, rng.randint(500, 1500))
        total_words += n
        front = [
            "---",
            f"title: {yaml_string(title)}",
            f"date: {date.strftime('%Y-%m-%dT%H:%M:%SZ')}",
            f"summary: {yaml_string(summary)}",
            "tags: [" + ", ".join(tags) + "]",
            "---",
        ]
        with open(os.path.join(args.out, slug + ".md"), "w", encoding="utf-8") as f:
            f.write("\n".join(front) + "\n\n" + text + "\n")
    print(f"wrote {args.count} posts, {total_words} words (seed {args.seed}) to {args.out}")


if __name__ == "__main__":
    main()
