#!/bin/bash
# Runs every benchmark measurement and appends one CSV row per run to results/raw.csv.
#
#   ./bench.sh [runs]        # default 5
#   SWIFT_ASTRO_PATH=../swift-astro ./bench.sh 5
#                            # re-run against a fixed package: Swift configurations use that
#                            # checkout instead of patched/ and patched-fast/, and rows go to
#                            # results-after-fixes/raw.csv so the original results stay intact
#
# Each row: config,kind,run,phase,seconds,max_rss_bytes,load1
# max_rss_bytes is /usr/bin/time -l's "maximum resident set size": for the site build it
# is the generator process (BlogSite or node); for `swift build` it is the largest single
# child process (a swift-frontend or the linker), not the sum of parallel jobs.
set -euo pipefail
cd "$(dirname "$0")"
BENCH=$PWD
RUNS=${1:-5}
if [ -n "${SWIFT_ASTRO_PATH:-}" ]; then
  FIXED=$(cd "$SWIFT_ASTRO_PATH" && pwd)
  OUT=$BENCH/results-after-fixes
else
  FIXED=""
  OUT=$BENCH/results
fi
mkdir -p "$OUT/logs"
CSV=$OUT/raw.csv
[ -f "$CSV" ] || echo "config,kind,run,phase,seconds,max_rss_bytes,load1,power" > "$CSV"
PATCHED=../patched/swift-astro
FAST=../patched-fast/swift-astro
ASTRO="node node_modules/astro/bin/astro.mjs"

# measure CONFIG KIND RUN PHASE -- command...
measure() {
  local config=$1 kind=$2 run=$3 phase=$4; shift 5
  local log="$OUT/logs/$config-$kind-$run-$phase.log" t="$OUT/logs/.time"
  local load1; load1=$(sysctl -n vm.loadavg | awk '{print $2}')
  # Power source per run: every reported run must be on AC.
  local power; power=$(pmset -g batt | head -1 | grep -q "AC Power" && echo ac || echo battery)
  [ "$power" = ac ] || echo "WARNING: on battery for $config $kind $run $phase" >&2
  /usr/bin/time -l -o "$t" "$@" > "$log" 2>&1 || { echo "FAILED: $config $kind $run $phase (see $log)"; cat "$t" >> "$log"; return 1; }
  local secs rss
  secs=$(awk '/ real /{print $1}' "$t")
  rss=$(awk '/maximum resident set size/{print $1}' "$t")
  cat "$t" >> "$log"
  if head -1 "$CSV" | grep -q ",power$"; then
    echo "$config,$kind,$run,$phase,$secs,$rss,$load1,$power" | tee -a "$CSV"
  else
    echo "$config,$kind,$run,$phase,$secs,$rss,$load1" | tee -a "$CSV"
  fi
}

# One run of each kind. Warm runs need a primed build first (prime_swift / prime_astro).
swift_cold() { # CONFIG RUN ASTROPATH SCRATCH CONTENT [env...]
  local config=$1 i=$2 path=$3 scratch=$4 content=$5; shift 5
  (cd swift-site && rm -rf "$scratch" dist.noindex
   export SWIFT_ASTRO_PATH=$path
   measure "$config" cold "$i" resolve -- swift package --scratch-path "$scratch" resolve
   measure "$config" cold "$i" compile -- swift build -c release --scratch-path "$scratch"
   measure "$config" cold "$i" site -- env BLOG_CONTENT="$content" "$@" "$scratch/release/BlogSite" build --out dist.noindex)
}

prime_swift() { # ASTROPATH SCRATCH CONTENT [env...]
  local path=$1 scratch=$2 content=$3; shift 3
  (cd swift-site && SWIFT_ASTRO_PATH=$path swift build -c release --scratch-path "$scratch" > /dev/null 2>&1
   env BLOG_CONTENT="$content" "$@" "$scratch/release/BlogSite" build --out dist.noindex > /dev/null 2>&1)
}

swift_warm() { # CONFIG RUN ASTROPATH SCRATCH CONTENT [env...]
  local config=$1 i=$2 path=$3 scratch=$4 content=$5; shift 5
  (cd swift-site
   export SWIFT_ASTRO_PATH=$path
   measure "$config" warm "$i" compile -- swift build -c release --scratch-path "$scratch"
   measure "$config" warm "$i" site -- env BLOG_CONTENT="$content" "$@" "$scratch/release/BlogSite" build --out dist.noindex)
}

# A site build into an empty output directory, with the compiled binary kept: the
# like-for-like comparison with Astro's cold build, without recompiling.
swift_fresh() { # CONFIG RUN SCRATCH CONTENT [env...]
  local config=$1 i=$2 scratch=$3 content=$4; shift 4
  (cd swift-site && rm -rf dist.noindex
   measure "$config" fresh "$i" site -- env BLOG_CONTENT="$content" "$@" "$scratch/release/BlogSite" build --out dist.noindex)
}

astro_cold() { # CONFIG RUN CONTENT [env...]
  local config=$1 i=$2 content=$3; shift 3
  (cd astro-site && rm -rf dist.noindex cache.noindex .astro node_modules/.astro node_modules/.vite
   measure "$config" cold "$i" site -- env BENCH_CONTENT="$content" "$@" $ASTRO build)
}

prime_astro() { # CONTENT [env...]
  local content=$1; shift
  (cd astro-site && env BENCH_CONTENT="$content" "$@" $ASTRO build > /dev/null 2>&1)
}

astro_warm() { # CONFIG RUN CONTENT [env...]
  local config=$1 i=$2 content=$3; shift 3
  (cd astro-site && measure "$config" warm "$i" site -- env BENCH_CONTENT="$content" "$@" $ASTRO build)
}

BIG=../content/posts
SMALL=../content/posts-50
HUGE=../content/posts-10k
[ -d content/posts-50 ] || python3 generate_posts.py --count 50 --out content/posts-50 > /dev/null
case " ${STEPS:-} " in *" 10k "*) [ -d content/posts-10k ] || python3 generate_posts.py --count 10000 --out content/posts-10k > /dev/null ;; esac

# Runs alternate between frameworks (run 1 of each, then run 2 of each, ...) so background
# load and the fanless laptop's thermal state hit both sides alike.
STEPS=${STEPS:-"cold warm small"}
for step in $STEPS; do
  for i in $(seq 1 "$RUNS"); do
    case $step in
      cold)
        astro_cold astro "$i" "$BIG"
        if [ -n "$FIXED" ]; then swift_cold swift-fixed "$i" "$FIXED" .build-fixed.noindex "$BIG"
        else swift_cold swift "$i" "$PATCHED" .build.noindex "$BIG"; fi
        astro_cold astro-defaults "$i" "$BIG" BENCH_ASTRO_DEFAULTS=1 ;;
      warm)
        if [ -n "$FIXED" ]; then
          # Warm swift-fixed: an unchanged rebuild, which may reuse budget sizes and skip
          # unchanged files. Warm-budgets-off: the same with budgets off.
          [ "$i" = 1 ] && prime_swift "$FIXED" .build-fixed.noindex "$BIG"
          prime_astro "$BIG"; astro_warm astro "$i" "$BIG"
          prime_astro "$BIG" BENCH_ASTRO_DEFAULTS=1; astro_warm astro-defaults "$i" "$BIG" BENCH_ASTRO_DEFAULTS=1
          swift_warm swift-fixed "$i" "$FIXED" .build-fixed.noindex "$BIG"
          swift_warm swift-fixed-budgets-off "$i" "$FIXED" .build-fixed.noindex "$BIG" BLOG_BUDGETS=off
          continue
        fi
        if [ "$i" = 1 ]; then prime_swift "$PATCHED" .build.noindex "$BIG"; prime_swift "$FAST" .build-fast.noindex "$BIG"; fi
        prime_astro "$BIG"; astro_warm astro "$i" "$BIG"
        prime_astro "$BIG" BENCH_ASTRO_DEFAULTS=1; astro_warm astro-defaults "$i" "$BIG" BENCH_ASTRO_DEFAULTS=1
        swift_warm swift "$i" "$PATCHED" .build.noindex "$BIG"
        swift_warm swift-apple "$i" "$PATCHED" .build.noindex "$BIG" SWIFT_ASTRO_BUDGET_COMPRESSION=apple
        swift_warm swift-fast-apple "$i" "$FAST" .build-fast.noindex "$BIG" SWIFT_ASTRO_BUDGET_COMPRESSION=apple ;;
      fresh)
        # Needs SWIFT_ASTRO_PATH. Astro has no build cache to keep, so its cold build is
        # the counterpart; budgets on and off show what the budget pass costs.
        [ -n "$FIXED" ] || { echo "the fresh step needs SWIFT_ASTRO_PATH"; exit 1; }
        [ "$i" = 1 ] && (cd swift-site && SWIFT_ASTRO_PATH=$FIXED swift build -c release --scratch-path .build-fixed.noindex > /dev/null 2>&1)
        astro_cold astro-fresh "$i" "$BIG"
        swift_fresh swift-fixed "$i" .build-fixed.noindex "$BIG"
        swift_fresh swift-fixed-budgets-off "$i" .build-fixed.noindex "$BIG" BLOG_BUDGETS=off ;;
      tuned)
        # Astro with build.concurrency raised, at 5,000 posts. Needs SWIFT_ASTRO_PATH.
        [ -n "$FIXED" ] || { echo "the tuned step needs SWIFT_ASTRO_PATH"; exit 1; }
        [ "$i" = 1 ] && (cd swift-site && SWIFT_ASTRO_PATH=$FIXED swift build -c release --scratch-path .build-fixed.noindex > /dev/null 2>&1)
        astro_cold astro-fresh "$i" "$BIG"
        astro_cold astro-c32 "$i" "$BIG" BENCH_ASTRO_CONCURRENCY=32
        swift_fresh swift-fixed "$i" .build-fixed.noindex "$BIG" ;;
      10k)
        # 10,000 posts: Astro at defaults, with build.concurrency 32, and with experimental
        # parallelPrerender (10 workers); swift-astro cold (with compile) and fresh. Then warm
        # rebuilds, with Astro's experimental incrementalBuild as one configuration.
        [ -n "$FIXED" ] || { echo "the 10k step needs SWIFT_ASTRO_PATH"; exit 1; }
        astro_cold astro-10k "$i" "$HUGE"
        astro_cold astro-10k-c32 "$i" "$HUGE" BENCH_ASTRO_CONCURRENCY=32
        astro_cold astro-10k-par10 "$i" "$HUGE" BENCH_ASTRO_PARALLEL=1 BENCH_ASTRO_WORKERS=10
        swift_cold swift-fixed-10k "$i" "$FIXED" .build-fixed.noindex "$HUGE"
        swift_fresh swift-fixed-10k-budgets-off "$i" .build-fixed.noindex "$HUGE" BLOG_BUDGETS=off
        prime_astro "$HUGE"; astro_warm astro-10k "$i" "$HUGE"
        prime_astro "$HUGE" BENCH_ASTRO_INCREMENTAL=1 BENCH_ASTRO_CONCURRENCY=32
        astro_warm astro-10k-inc-c32 "$i" "$HUGE" BENCH_ASTRO_INCREMENTAL=1 BENCH_ASTRO_CONCURRENCY=32
        prime_swift "$FIXED" .build-fixed.noindex "$HUGE"; swift_warm swift-fixed-10k "$i" "$FIXED" .build-fixed.noindex "$HUGE" ;;
      small)
        astro_cold astro-50 "$i" "$SMALL"
        if [ -n "$FIXED" ]; then
          swift_cold swift-fixed-50 "$i" "$FIXED" .build-fixed.noindex "$SMALL"
          prime_astro "$SMALL"; astro_warm astro-50 "$i" "$SMALL"
          prime_swift "$FIXED" .build-fixed.noindex "$SMALL"; swift_warm swift-fixed-50 "$i" "$FIXED" .build-fixed.noindex "$SMALL"
          continue
        fi
        swift_cold swift-50 "$i" "$PATCHED" .build.noindex "$SMALL"
        prime_astro "$SMALL"; astro_warm astro-50 "$i" "$SMALL"
        prime_swift "$PATCHED" .build.noindex "$SMALL"; swift_warm swift-50 "$i" "$PATCHED" .build.noindex "$SMALL" ;;
    esac
  done
done
echo "done"
