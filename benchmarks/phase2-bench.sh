#!/bin/bash
# Phase 2 benchmark: the 5,000-post site with one hero image per post, and the compile cost
# of a site without images before and after phase 2. One CSV row per measurement goes to
# results-phase2/raw.csv, with the power source of each run.
#
#   ./generate_images.sh            # once: writes the 5,000 source images
#   BASE=/path/to/main/swift-astro ./phase2-bench.sh
#
# COLD_RUNS (default 2) sets the runs of the slow image steps, RUNS (default 3) the rest.
#
# BASE is a checkout of swift-astro before phase 2 (for the no-image compile comparison).
#
# Steps (STEPS="compile cold warm" by default):
#   compile  no-image site, cold `swift build -c release`, BASE against this checkout,
#            interleaved run by run
#   cold     image site: empty build directory, empty image cache, empty dist/: compile,
#            then the site build, which encodes every variant (AVIF effort 4, the default)
#   cold-e0  the same site build with AVIF effort 0, into its own cache and output
#   noop     no-image site, already compiled: a no-op `swift build`, BASE against this checkout
#   cold-compile  image site: empty build directory, compile only
#   warm     image site: no-op compile, then the site build with the cache and dist/ in place
#   restore  image site, compiled: empty dist/ but a full image cache (CI with the cache
#            restored): the site build links every variant from the cache
set -euo pipefail
cd "$(dirname "$0")"
RUNS=${RUNS:-3}
COLD_RUNS=${COLD_RUNS:-2}
CURRENT=$(cd ../swift-astro && pwd)
BASE=${BASE:?set BASE to a swift-astro checkout from before phase 2}
OUT=$PWD/results-phase2
mkdir -p "$OUT/logs"
CSV=$OUT/raw.csv
[ -f "$CSV" ] || echo "config,kind,run,phase,seconds,max_rss_bytes,load1,power,start,end" > "$CSV"
CONTENT=../content/posts

measure() { # CONFIG KIND RUN PHASE -- command...
  local config=$1 kind=$2 run=$3 phase=$4; shift 5
  local log="$OUT/logs/$config-$kind-$run-$phase.log" t="$OUT/logs/.time"
  local load1; load1=$(sysctl -n vm.loadavg | awk '{print $2}')
  local power; power=$(pmset -g batt | head -1 | grep -q "AC Power" && echo ac || echo battery)
  [ "$power" = ac ] || echo "WARNING: on battery for $config $kind $run $phase" >&2
  local start; start=$(date +%s)
  /usr/bin/time -l -o "$t" "$@" > "$log" 2>&1 || { echo "FAILED: $config $kind $run $phase (see $log)"; cat "$t" >> "$log"; return 1; }
  local secs rss
  secs=$(awk '/ real /{print $1}' "$t")
  rss=$(awk '/maximum resident set size/{print $1}' "$t")
  cat "$t" >> "$log"
  echo "$config,$kind,$run,$phase,$secs,$rss,$load1,$power,$start,$(date +%s)" | tee -a "$CSV"
}

SCRATCH_IMG=.build-phase2-images.noindex
for step in ${STEPS:-compile noop cold cold-e0 cold-compile warm restore}; do
  n=$RUNS; case $step in cold|cold-e0) n=$COLD_RUNS ;; esac
  for i in $(seq 1 "$n"); do
    case $step in
      compile)
        # A site without images has no Assets/ folder. The plugin reads the folder even when
        # the manifest excludes it, so move the generated images aside for this step.
        ASIDE=$PWD/swift-site/.assets-aside.noindex
        [ -d swift-site/Sources/BlogSite/Assets ] && mv swift-site/Sources/BlogSite/Assets "$ASIDE"
        trap '[ -d "$ASIDE" ] && mv "$ASIDE" swift-site/Sources/BlogSite/Assets' EXIT
        for config in base current; do
          path=$BASE; [ $config = current ] && path=$CURRENT
          (cd swift-site && rm -rf .build-phase2-$config.noindex
           export SWIFT_ASTRO_PATH=$path
           unset BLOG_IMAGES
           swift package --scratch-path .build-phase2-$config.noindex resolve > /dev/null 2>&1
           measure "noimages-$config" cold "$i" compile -- swift build -c release --scratch-path .build-phase2-$config.noindex)
        done
        [ -d "$ASIDE" ] && mv "$ASIDE" swift-site/Sources/BlogSite/Assets; trap - EXIT ;;
      cold)
        (cd swift-site && rm -rf $SCRATCH_IMG dist-images.noindex .swift-astro-build
         export SWIFT_ASTRO_PATH=$CURRENT BLOG_IMAGES=1
         swift package --scratch-path $SCRATCH_IMG resolve > /dev/null 2>&1
         measure images cold "$i" compile -- swift build -c release --scratch-path $SCRATCH_IMG
         measure images cold "$i" site -- env BLOG_CONTENT=$CONTENT $SCRATCH_IMG/release/BlogSite build --out dist-images.noindex) ;;
      noop)
        ASIDE=$PWD/swift-site/.assets-aside.noindex
        [ -d swift-site/Sources/BlogSite/Assets ] && mv swift-site/Sources/BlogSite/Assets "$ASIDE"
        trap '[ -d "$ASIDE" ] && mv "$ASIDE" swift-site/Sources/BlogSite/Assets' EXIT
        for config in base current; do
          path=$BASE; [ $config = current ] && path=$CURRENT
          (cd swift-site && export SWIFT_ASTRO_PATH=$path && unset BLOG_IMAGES
           swift build -c release --scratch-path .build-phase2-$config.noindex > /dev/null 2>&1
           measure "noimages-$config" noop "$i" compile -- swift build -c release --scratch-path .build-phase2-$config.noindex)
        done
        [ -d "$ASIDE" ] && mv "$ASIDE" swift-site/Sources/BlogSite/Assets; trap - EXIT ;;
      cold-compile)
        (cd swift-site && rm -rf $SCRATCH_IMG
         export SWIFT_ASTRO_PATH=$CURRENT BLOG_IMAGES=1
         swift package --scratch-path $SCRATCH_IMG resolve > /dev/null 2>&1
         measure images cold-compile "$i" compile -- swift build -c release --scratch-path $SCRATCH_IMG) ;;
      cold-e0)
        (cd swift-site && rm -rf dist-images-e0.noindex .swift-astro-build-e0
         export SWIFT_ASTRO_PATH=$CURRENT BLOG_IMAGES=1
         [ -x $SCRATCH_IMG/release/BlogSite ] || swift build -c release --scratch-path $SCRATCH_IMG > /dev/null 2>&1
         measure images-effort0 cold "$i" site -- env BLOG_CONTENT=$CONTENT BLOG_AVIF_EFFORT=0 $SCRATCH_IMG/release/BlogSite build --out dist-images-e0.noindex --image-cache .swift-astro-build-e0) ;;
      warm)
        (cd swift-site
         export SWIFT_ASTRO_PATH=$CURRENT BLOG_IMAGES=1
         [ -x $SCRATCH_IMG/release/BlogSite ] || swift build -c release --scratch-path $SCRATCH_IMG > /dev/null 2>&1
         [ -d dist-images.noindex ] || env BLOG_CONTENT=$CONTENT $SCRATCH_IMG/release/BlogSite build --out dist-images.noindex > /dev/null 2>&1
         measure images warm "$i" compile -- swift build -c release --scratch-path $SCRATCH_IMG
         measure images warm "$i" site -- env BLOG_CONTENT=$CONTENT $SCRATCH_IMG/release/BlogSite build --out dist-images.noindex) ;;
      restore)
        (cd swift-site && rm -rf dist-images.noindex
         export SWIFT_ASTRO_PATH=$CURRENT BLOG_IMAGES=1
         measure images restore "$i" site -- env BLOG_CONTENT=$CONTENT $SCRATCH_IMG/release/BlogSite build --out dist-images.noindex) ;;
    esac
  done
done
echo done
