#!/usr/bin/env python3
"""Markdown table (median and range) from bench.py CSV output.
Usage: python3 -I bench/summarize.py results/timings.csv"""
import csv, statistics, sys, collections

rows = list(csv.DictReader(open(sys.argv[1])))
g = collections.defaultdict(list)
loads = collections.defaultdict(list)
power = collections.Counter()
for r in rows:
    g[(r['variant'], r['config'], r['kind'])].append(float(r['seconds']))
    loads[r['variant']].append(float(r['load1_before']))
    power[r['power']] += 1
variants = list(dict.fromkeys(r['variant'] for r in rows))

def cell(xs):
    if not xs: return 'n/a'
    return f'{statistics.median(xs):.1f} ({min(xs):.1f}-{max(xs):.1f}, n={len(xs)})'

print('| variant | cold debug | cold release | incremental debug | incremental release | load1 before (median) |')
print('|---|---|---|---|---|---|')
for v in variants:
    print(f'| {v} | ' + ' | '.join(cell(g[(v, c, k)]) for k, c in
          [('cold', 'debug'), ('cold', 'release'), ('incremental', 'debug'), ('incremental', 'release')])
          + f' | {statistics.median(loads[v]):.1f} |')
print()
print('power:', dict(power))
