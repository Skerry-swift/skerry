# schema-spike

Measures how expensive Swift types generated from the full schema.org vocabulary are to compile,
and which code shape makes them cheap. Results: [RESULTS.md](RESULTS.md).

```
vocab/       schema.org 30.1 vocabulary (schemaorg-current-https.jsonld), pinned
gen/gen.py   generator (Python 3, stdlib only)
gen/app/     usage/sanity app, the same source for every variant
gen/validate.py  checks App output against the vocabulary
bench/       timing harness (bench.py) and table builder (summarize.py)
variants/    generated packages a-g plus z (baseline, no schema module)
results/     raw CSVs and -stats-output-dir JSON
```

Regenerate:

```
python3 -I gen/gen.py vocab/schemaorg-current-https-30.1.jsonld variants --variants a,b,c,d,e
python3 -I gen/gen.py vocab/schemaorg-current-https-30.1.jsonld /tmp/sub --variants b --only "$(cat variants/site-types.txt)"   # -> variants/f
python3 -I gen/gen.py vocab/schemaorg-current-https-30.1.jsonld /tmp/sub --variants e --only "$(cat variants/site-types.txt)"   # -> variants/g
```

(For f and g, move the generated `b`/`e` folder to `variants/f` or `variants/g` and rename the package.)

Time: `python3 -I bench/bench.py results/timings.csv` then `python3 -I bench/summarize.py results/timings.csv`.
