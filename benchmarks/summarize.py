#!/usr/bin/env python3
"""Turns results/raw.csv into the median/range table for RESULTS.md.

    python3 summarize.py [results/raw.csv]
"""
import collections
import csv
import statistics
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "results/raw.csv"
rows = list(csv.DictReader(open(path)))

# (config, kind, run) -> {phase: (seconds, rss)}
runs = collections.defaultdict(dict)
loads = collections.defaultdict(list)
for r in rows:
    runs[(r["config"], r["kind"], r["run"])][r["phase"]] = (float(r["seconds"]), int(r["max_rss_bytes"]))
    loads[(r["config"], r["kind"])].append(float(r["load1"]))

# (config, kind) -> metric -> [values]
series = collections.defaultdict(lambda: collections.defaultdict(list))
for (config, kind, _), phases in runs.items():
    s = series[(config, kind)]
    total = 0.0
    for phase in ("compile", "site"):
        if phase in phases:
            total += phases[phase][0]
            s[f"{phase} s"].append(phases[phase][0])
    if "resolve" in phases:
        s["resolve s"].append(phases["resolve"][0])
    s["total s"].append(total)
    if "site" in phases:
        s["site peak RSS MB"].append(phases["site"][1] / 1e6)
    if "compile" in phases:
        s["compiler peak RSS MB"].append(phases["compile"][1] / 1e6)


def fmt(values):
    med = statistics.median(values)
    lo, hi = min(values), max(values)
    digits = 0 if med >= 100 else 1 if med >= 10 else 2
    return f"{med:.{digits}f} ({lo:.{digits}f}–{hi:.{digits}f})"


print("| Config | Kind | n | Metric | Median (min–max) |")
print("| --- | --- | --- | --- | --- |")
for (config, kind) in sorted(series):
    s = series[(config, kind)]
    for metric in ("total s", "resolve s", "compile s", "site s", "site peak RSS MB", "compiler peak RSS MB"):
        if metric in s:
            print(f"| {config} | {kind} | {len(s[metric])} | {metric} | {fmt(s[metric])} |")
print()
print("| Config | Kind | load average (1 min) at run start, median (min–max) |")
print("| --- | --- | --- |")
for key in sorted(loads):
    print(f"| {key[0]} | {key[1]} | {fmt(loads[key])} |")
