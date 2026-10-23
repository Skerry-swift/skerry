#!/bin/bash
# The macOS half of the phase 2 gate (DESIGN.md, Decisions, "Phase 2 gate"; swift-astro/README.md,
# "Phase 2 gate"), run on a Mac from the repository root or anywhere:
#
#   ./scripts/macos-gate.sh                       # tests, sample, linux, compare
#   STEPS="sample compare" LINUX_DIST=/path/to/linux/dist ./scripts/macos-gate.sh
#   STEPS=timing ./scripts/macos-gate.sh          # the phase 2 compile timing, AC power only
#
# Steps (STEPS="tests sample linux compare" by default):
#   tests    swift test in swift-astro and swift-astro-images, with Homebrew libvips
#   sample   the sample site built with libvips into $OUT/macos, release, production stage
#   linux    the same build in the swift:6.4 image (Docker Desktop), into $OUT/linux;
#            skip it and set LINUX_DIST to compare against a build made elsewhere
#   compare  every file except the image variants and the build index must be byte-identical;
#            the variants must have the same names; differing AVIF bytes are expected
#   timing   benchmarks/phase2-bench.sh STEPS="compile noop": a site without images, cold and
#            no-op release compiles, against a worktree of main before phase 2 (BASE_REV)
#
# OUT (default .gate-macos.noindex at the repository root) holds the outputs, the image caches
# and the log. Both builds start from an empty output and an empty image cache.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
OUT=${OUT:-$ROOT/.gate-macos.noindex}
STEPS=${STEPS:-tests sample linux compare}
BASE_REV=${BASE_REV:-f5dc38a}   # main just before "Phase 2: Image and Font assets"
SITE_ENV=(SWIFT_ASTRO_STAGE=production SITE_URL=https://fieldnotes.example)
mkdir -p "$OUT"
LOG=$OUT/gate.log
: > "$LOG"

say() { echo "== $*" | tee -a "$LOG" >&2; }
fail() { echo "FAIL: $*" | tee -a "$LOG" >&2; exit 1; }

[ "$(uname)" = Darwin ] || fail "this is the macOS half; run it on a Mac"
command -v swift >/dev/null || fail "swift is not installed (Xcode with Swift 6.4)"
command -v brew >/dev/null || fail "Homebrew is not installed"
say "$(swift --version 2>&1 | head -1)"
swift --version 2>&1 | grep -q "Swift version 6\.4" || echo "WARNING: the gate was run with Swift 6.4" | tee -a "$LOG" >&2
for formula in vips brotli; do
    brew list --versions "$formula" >/dev/null || { say "brew install $formula"; brew install "$formula"; }
done
VIPS_VERSION=$(pkg-config --modversion vips)
say "libvips $VIPS_VERSION (Homebrew)"
power() { pmset -g batt | head -1 | grep -q "AC Power" && echo ac || echo battery; }

# build_sample <dist> <image cache>: the sample site on this Mac
build_sample() {
    rm -rf "$1" "$2"
    (cd swift-astro-server &&
     env "${SITE_ENV[@]}" swift run -c release SampleSite build --out "$1" --image-cache "$2") 2>&1 | tee -a "$LOG" ||
        fail "macOS sample build"
}

for step in $STEPS; do
    case $step in
    tests)
        for package in swift-astro swift-astro-images; do
            say "$package: swift test"
            status=0
            (cd $package && swift test > "$OUT/test-$package.log" 2>&1) || status=$?
            cat "$OUT/test-$package.log" >> "$LOG"
            grep -E "Executed [0-9]+ tests|Test run with|error:" "$OUT/test-$package.log" >&2 || true
            [ $status = 0 ] || fail "$package tests (see $OUT/test-$package.log)"
        done ;;
    sample)
        say "sample site, macOS: $OUT/macos"
        build_sample "$OUT/macos" "$OUT/cache-macos" ;;
    linux)
        command -v docker >/dev/null && docker info >/dev/null 2>&1 ||
            fail "Docker is not running; start Docker Desktop, or skip this step and set LINUX_DIST"
        say "sample site, swift:6.4 Linux image: $OUT/linux"
        rm -rf "$OUT/linux" "$OUT/cache-linux"
        # The build directory is a volume and the image cache is under $OUT, so the Linux
        # build does not touch the Mac's .build folders or image cache.
        docker run --rm -v "$ROOT:/src" -v "$OUT:/out" -v swift-astro-gate-linux-build:/build \
            -w /src/swift-astro-server -e SWIFT_ASTRO_STAGE=production -e SITE_URL=https://fieldnotes.example \
            -e DEBIAN_FRONTEND=noninteractive swift:6.4 bash -c '
                apt-get update -qq && apt-get install -y -qq --no-install-recommends \
                    zlib1g-dev brotli libvips-dev libheif-plugin-aomenc >/dev/null &&
                echo "libvips $(pkg-config --modversion vips) (apt)" &&
                swift run -c release --scratch-path /build SampleSite build --out /out/linux --image-cache /out/cache-linux' 2>&1 | tee -a "$LOG" ||
            fail "Linux sample build" ;;
    compare)
        mac=$OUT/macos linux=${LINUX_DIST:-$OUT/linux}
        [ -d "$mac" ] || fail "no macOS build at $mac; run the sample step"
        [ -d "$linux" ] || fail "no Linux build at $linux; run the linux step or set LINUX_DIST"
        say "compare $mac against $linux"
        files() { (cd "$1" && find . -type f ! -name .swift-astro-build | sed 's#^\./##' | LC_ALL=C sort); }
        if ! diff <(files "$mac") <(files "$linux") > "$OUT/names.diff"; then
            cat "$OUT/names.diff" | tee -a "$LOG"
            fail "the builds wrote different file names (see $OUT/names.diff)"
        fi
        same=0 variants=0 avif=0 bad=()
        while IFS= read -r f; do
            if cmp -s "$mac/$f" "$linux/$f"; then
                case $f in _astro/images/*) variants=$((variants + 1)) ;; *) same=$((same + 1)) ;; esac
            else
                case $f in
                _astro/images/*.avif) variants=$((variants + 1)) avif=$((avif + 1)) ;;
                *) bad+=("$f") ;;
                esac
            fi
        done < <(files "$mac")
        say "$same files byte-identical outside the variants; $variants variants with the same names, $avif AVIF files with different bytes"
        if [ ${#bad[@]} -gt 0 ]; then
            printf '  differs: %s\n' "${bad[@]}" | tee -a "$LOG" >&2
            for f in "${bad[@]}"; do diff "$mac/$f" "$linux/$f" >> "$OUT/content.diff" 2>&1 || true; done
            fail "${#bad[@]} files differ (see $OUT/content.diff); only AVIF variants may"
        fi
        say "parity holds" ;;
    timing)
        [ "$(power)" = ac ] || fail "the timing runs only on AC power (working rules); plug in and rerun"
        BASE=$OUT/base-$BASE_REV
        if [ ! -d "$BASE" ]; then
            say "worktree of $BASE_REV at $BASE"
            git worktree add --detach "$BASE" "$BASE_REV" >/dev/null
        fi
        say "benchmarks/phase2-bench.sh STEPS=\"compile noop\", BASE=$BASE/swift-astro; results in benchmarks/results-phase2/raw.csv"
        STEPS="compile noop" BASE="$BASE/swift-astro" ./benchmarks/phase2-bench.sh 2>&1 | tee -a "$LOG" || fail "timing" ;;
    *) fail "unknown step $step (tests, sample, linux, compare, timing)" ;;
    esac
done
say "done ($(power) power); log at $LOG"
