#!/usr/bin/env python3
"""Check App output against the vocabulary: every @type is a schema.org class, every property
applies to the node's type (domainIncludes over ancestors), nested nodes fit the property's range,
and enumeration IRIs are members of a range enumeration.
Usage: python3 -I gen/validate.py VOCAB.jsonld APP_OUTPUT.txt"""
import json, sys
sys.path.insert(0, __import__('os').path.dirname(__file__))
from gen import Vocab, DATATYPES
v = Vocab(sys.argv[1])
problems, nodes = [], 0
def check(node, path):
    global nodes
    nodes += 1
    t = node.get('@type')
    if t not in v.classes: problems.append(f'{path}: unknown @type {t}'); return
    anc = set(v.ancestors(t))
    for k, val in node.items():
        if k.startswith('@'): continue
        if k not in v.props: problems.append(f'{path}.{k}: unknown property'); continue
        if not anc & set(v.prop_domains[k]): problems.append(f'{path}.{k}: not a property of {t}'); continue
        ranges = v.prop_ranges[k]
        if isinstance(val, dict):
            st = val.get('@type')
            if not any(r in v.ancestors(st) for r in ranges if r in v.classes): problems.append(f'{path}.{k}: {st} not in range {ranges}')
            check(val, f'{path}.{k}')
        elif isinstance(val, str) and val.startswith('https://schema.org/'):
            m = val[len('https://schema.org/'):]
            if not any(m in v.members.get(r, []) for r in ranges) and 'URL' not in ranges and 'Text' not in ranges:
                problems.append(f'{path}.{k}: {m} not a member of {ranges}')
        elif isinstance(val, bool):
            if 'Boolean' not in ranges: problems.append(f'{path}.{k}: bool not in {ranges}')
        elif isinstance(val, (int, float)):
            if not {'Number', 'Integer', 'Float'} & set(ranges): problems.append(f'{path}.{k}: number not in {ranges}')
for line in open(sys.argv[2]):
    if line.startswith('{'):
        d = json.loads(line)
        assert d.pop('@context') == 'https://schema.org'
        check(d, d['@type'])
print(f'{nodes} nodes checked, {len(problems)} problems')
for p in problems: print(' ', p)
sys.exit(1 if problems else 0)
