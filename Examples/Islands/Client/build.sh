#!/bin/sh
# Builds the islands into Client/dist. Needs the Swift 6.4.1 toolchain from swift.org, its
# Embedded Wasm SDK and wasm-opt.
set -e
cd "$(dirname "$0")"
TOOLCHAIN=${TOOLCHAIN:-$HOME/Library/Developer/Toolchains/swift-6.4.1-RELEASE.xctoolchain}
PATH="$TOOLCHAIN/usr/bin:$PATH" \
  swift package --swift-sdk swift-6.4.1-RELEASE_wasm-embedded --toolset reactor.json js -c release --product App
mkdir -p dist
cp .build/plugins/PackageToJS/outputs/Package/App.wasm .build/plugins/PackageToJS/outputs/Package/runtime.js dist/
