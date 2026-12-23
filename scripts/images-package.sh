#!/bin/bash
# Clones skerry-images, or updates the clone, into .build/skerry-images and prints its path,
# so that its tests can run against this checkout of Skerry instead of `main` on GitHub.
#
#   cd "$(./scripts/images-package.sh)" && swift test
set -euo pipefail
cd "$(dirname "$0")/.."
DIR=$PWD/.build/skerry-images
if [ -d "$DIR/.git" ]; then
    git -C "$DIR" pull -q --ff-only >&2
else
    git clone -q https://github.com/Skerry-swift/skerry-images.git "$DIR" >&2
fi
# `edit` fails when an earlier run already pointed the package here.
[ -e "$DIR/Packages/skerry" ] || swift package --package-path "$DIR" edit skerry --path "$PWD" >&2
echo "$DIR"
