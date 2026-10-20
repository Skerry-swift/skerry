#!/bin/bash
# usage: bench.sh <site dir> <swift-astro path> <label>
cd "$1"; export SWIFT_ASTRO_PATH="$2"; L=$3
t(){ /usr/bin/perl -MTime::HiRes=time -e '$s=time; system(@ARGV); printf "%.2f\n", time-$s' -- "$@"; }
B="swift build -c release --scratch-path .b"
cp Sources/BlogSite/Pages.swift /tmp/pages.$L.bak 2>/dev/null || cp Sources/BlogSite/Pages.swift ./Pages.swift.bak
[ -d .b ] || echo "$L cold $(t sh -c "$B >/dev/null 2>&1")"
$B >/dev/null 2>&1
for i in 1 2 3; do echo "$L noop $(t sh -c "$B >/dev/null 2>&1")"; done
for i in 1 2 3; do cp Pages.swift.bak Sources/BlogSite/Pages.swift 2>/dev/null; echo "let m$i = $i" >> Sources/BlogSite/Pages.swift; echo "$L edit $(t sh -c "$B >/dev/null 2>&1")"; done
for i in 1 2 3; do echo "$L nocache $(t sh -c "$B --manifest-cache none >/dev/null 2>&1")"; done
for i in 1 2 3; do echo "$L graph $(t sh -c "swift package --scratch-path .b show-dependencies --manifest-cache none >/dev/null 2>&1")"; done
