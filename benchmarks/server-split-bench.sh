#!/bin/bash
# usage: bench.sh <site dir> <swift-astro path> <label>
cd "$1"; export SWIFT_ASTRO_PATH="$2"; L=$3
# Prints the wall time, with FAILED appended when the command exits non-zero.
t(){ /usr/bin/perl -MTime::HiRes=time -e '$s=time; $r=system(@ARGV); printf "%.2f%s\n", time-$s, $r ? " FAILED" : ""' -- "$@"; }
B="swift build -c release --scratch-path .b"
# Each edit restores this pristine copy and appends one line, so repeated rounds in the same
# site directory never redeclare a constant (which made every later edit build fail fast).
[ -f Pages.swift.bak ] || cp Sources/BlogSite/Pages.swift Pages.swift.bak
[ -d .b ] || echo "$L cold $(t sh -c "$B >/dev/null 2>&1")"
$B >/dev/null 2>&1
for i in 1 2 3; do echo "$L noop $(t sh -c "$B >/dev/null 2>&1")"; done
for i in 1 2 3; do cp Pages.swift.bak Sources/BlogSite/Pages.swift; echo "let m$i = $i" >> Sources/BlogSite/Pages.swift; echo "$L edit $(t sh -c "$B >/dev/null 2>&1")"; done
for i in 1 2 3; do echo "$L nocache $(t sh -c "$B --manifest-cache none >/dev/null 2>&1")"; done
for i in 1 2 3; do echo "$L graph $(t sh -c "swift package --scratch-path .b show-dependencies --manifest-cache none >/dev/null 2>&1")"; done
