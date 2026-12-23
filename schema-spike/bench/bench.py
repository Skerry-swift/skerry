#!/usr/bin/env python3
"""Cold + incremental build timings for the generated variants.

Usage: python3 -I bench/bench.py OUT.csv [--variants a,b,...] [--configs debug,release] [--runs 3] [--swift PATH]

Each cold run deletes its scratch directory first. After each cold build, the app's
Edit.swift is changed and the package rebuilt (incremental, app-only edit).
Rounds are interleaved (run -> config -> variant) so slow drift in background load
spreads across variants. Load average and power source are recorded per build.
"""
import csv, os, shutil, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRATCH = os.environ.get('SPIKE_SCRATCH', os.path.join(tempfile.gettempdir(), 'schema-spike-bench'))

def arg(name, default):
    a = sys.argv
    return a[a.index(name) + 1] if name in a else default

def power():
    out = subprocess.run(['pmset', '-g', 'batt'], capture_output=True, text=True).stdout
    return 'AC' if "AC Power" in out else 'battery'

def wait_for_ac():
    """Builds only run on AC power; pause (and say so) while on battery."""
    if power() == 'AC': return
    print('waiting for AC power', time.strftime('%H:%M:%S'), flush=True)
    while power() != 'AC': time.sleep(10)
    time.sleep(30)  # let the machine settle
    print('AC power back', time.strftime('%H:%M:%S'), flush=True)

def load():
    return os.getloadavg()[0]

def build(swift, pkg, scratch, config):
    t = time.perf_counter()
    p = subprocess.run([swift, 'build', '-c', config, '--package-path', pkg, '--scratch-path', scratch],
                       capture_output=True, text=True)
    dt = time.perf_counter() - t
    if p.returncode != 0:
        sys.stderr.write(p.stdout[-3000:] + p.stderr[-3000:])
        raise SystemExit(f'build failed: {pkg} {config}')
    return dt

def main():
    out = sys.argv[1]
    variants = arg('--variants', 'z,f,g,e,c,d,a,b').split(',')
    configs = arg('--configs', 'debug,release').split(',')
    runs = int(arg('--runs', '3'))
    swift = arg('--swift', 'swift')
    new = not os.path.exists(out)
    f = open(out, 'a', newline='')
    w = csv.writer(f)
    if new: w.writerow(['variant', 'config', 'run', 'kind', 'seconds', 'load1_before', 'load1_after', 'power', 'swift', 'time'])
    # power is sampled before each build; a build that saw battery at the end is flagged too
    for run in range(1, runs + 1):
        for config in configs:
            for v in variants:
                pkg = os.path.join(ROOT, 'variants', v)
                scratch = os.path.join(SCRATCH, f'{v}-{config}')
                shutil.rmtree(scratch, ignore_errors=True)
                wait_for_ac()
                l0, pw = load(), power()
                cold = build(swift, pkg, scratch, config)
                l1 = load()
                if power() != 'AC': pw = 'AC->battery'

                w.writerow([v, config, run, 'cold', f'{cold:.2f}', f'{l0:.2f}', f'{l1:.2f}', pw, swift, time.strftime('%H:%M:%S')]); f.flush()
                print(f'{v} {config} run{run} cold {cold:.1f}s load {l0:.1f}->{l1:.1f} {pw}', flush=True)
                edit = os.path.join(pkg, 'Sources', 'App', 'Edit.swift')
                orig = open(edit).read()
                try:
                    wait_for_ac()
                    open(edit, 'w').write(orig.replace('"edit 0"', f'"edit {run}-{time.time_ns()}"'))
                    l0 = load()
                    inc = build(swift, pkg, scratch, config)
                    l1 = load()
                finally:
                    open(edit, 'w').write(orig)
                w.writerow([v, config, run, 'incremental', f'{inc:.2f}', f'{l0:.2f}', f'{l1:.2f}', pw, swift, time.strftime('%H:%M:%S')]); f.flush()
                print(f'{v} {config} run{run} incremental {inc:.2f}s', flush=True)
                shutil.rmtree(scratch, ignore_errors=True)

if __name__ == '__main__':
    main()
