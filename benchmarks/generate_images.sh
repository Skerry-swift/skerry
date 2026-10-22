#!/bin/bash
# Writes one distinct 1200×800 JPEG per post for the phase 2 benchmark, into
# swift-site/Sources/BlogSite/Assets/posts/<slug>.jpg (BLOG_IMAGES=1 builds use them).
#
#   ./generate_images.sh [content dir, default content/posts]
#
# Each image is a different crop of one lightly blurred noise canvas, so no two are alike.
# The result is fine grey grain, which compresses worse than most photos: a pessimistic
# case for encode time and file size. Needs the vips CLI.
set -euo pipefail
cd "$(dirname "$0")"
CONTENT=${1:-content/posts}
OUT=swift-site/Sources/BlogSite/Assets/posts
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"
# A 4800×3200 colour canvas: three noise bands, lightly blurred.
for band in 1 2 3; do
  vips gaussnoise "$WORK/n$band.v" 4800 3200 --sigma 50 --mean 128 --seed $band
  vips gaussblur "$WORK/n$band.v" "$WORK/b$band.v" 3
done
vips bandjoin "$WORK/b1.v $WORK/b2.v $WORK/b3.v" "$WORK/joined.v"
vips cast "$WORK/joined.v" "$WORK/canvas.v" uchar
# One crop per post at a position derived from its index, 10 at a time.
ls "$CONTENT" | grep '\.md$' | sort | awk '{print NR-1, substr($0, 1, length($0) - 3)}' |
  xargs -P "$(sysctl -n hw.ncpu 2>/dev/null || nproc)" -n 2 sh -c '
    i=$0; slug=$1
    x=$(( (i * 397) % 3600 )); y=$(( (i * 211) % 2400 ))
    [ -f "'"$OUT"'/$slug.jpg" ] || vips crop "'"$WORK"'/canvas.v" "'"$OUT"'/$slug.jpg[Q=82,strip]" $x $y 1200 800'
ls "$OUT" | wc -l
