#!/bin/bash
# Runs the packages in the swift:6.4 Linux image, the environment of the Linux half of the
# phase 2 gate. Works where download.swift.org is blocked: the toolchain comes from Docker Hub,
# packages from GitHub and libvips from the Ubuntu mirrors.
#
#   ./scripts/linux.sh                                  # the default checks below
#   ./scripts/linux.sh Examples/SampleSite swift build
#   ./scripts/linux.sh . bash                      # a shell in the core package
#
# Default checks, as GitHub CI runs them:
#   .              swift test, in plain swift:6.4 (no libvips installed)
#   skerry-images  swift test, with libvips, cloned from its repository and run against this checkout
#   .              swift test --traits Server,Database,Content, in its own build folder
#   Examples/SampleSite  swift build, with libvips
#
# Behind an HTTPS proxy (HTTPS_PROXY set), containers use the host network, since the proxy
# may listen on loopback only, and trust CA_BUNDLE (default /etc/ssl/certs/ca-certificates.crt).
#
# IMAGE (default swift:6.4) is the base; the libvips image, skerry-linux:6.4, is built
# from it once and reused. REBUILD=1 rebuilds it.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
IMAGE=${IMAGE:-swift:6.4}
VIPS_IMAGE=skerry-linux:${IMAGE#*:}
CA_BUNDLE=${CA_BUNDLE:-/etc/ssl/certs/ca-certificates.crt}

if ! docker info >/dev/null 2>&1; then
    command -v dockerd >/dev/null || { echo "docker is not installed" >&2; exit 1; }
    echo "starting dockerd" >&2
    dockerd >/tmp/dockerd.log 2>&1 &
    for _ in $(seq 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
    docker info >/dev/null 2>&1 || { echo "dockerd did not start; see /tmp/dockerd.log" >&2; exit 1; }
fi

NET=()
TRUST=:
if [ -n "${HTTPS_PROXY:-${https_proxy:-}}" ]; then
    PROXY=${HTTPS_PROXY:-$https_proxy}
    NET=(--network host
         -e HTTPS_PROXY="$PROXY" -e https_proxy="$PROXY"
         -e HTTP_PROXY="${HTTP_PROXY:-$PROXY}" -e http_proxy="${HTTP_PROXY:-$PROXY}"
         -e NO_PROXY="${NO_PROXY:-}" -e no_proxy="${NO_PROXY:-}")
    if [ -f "$CA_BUNDLE" ]; then
        NET+=(-v "$CA_BUNDLE:/usr/local/share/ca-certificates/proxy-ca.crt:ro")
        TRUST='update-ca-certificates >/dev/null 2>&1'
    fi
fi

docker image inspect "$IMAGE" >/dev/null 2>&1 || docker pull "$IMAGE"

vips_image() {
    if [ -n "${REBUILD:-}" ] || ! docker image inspect "$VIPS_IMAGE" >/dev/null 2>&1; then
        echo "building $VIPS_IMAGE (libvips from apt)" >&2
        docker rm -f skerry-linux-build >/dev/null 2>&1 || true
        docker run --name skerry-linux-build ${NET[@]+"${NET[@]}"} "$IMAGE" bash -c "$TRUST
            apt-get update -qq &&
            DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libvips-dev >/dev/null &&
            rm -rf /var/lib/apt/lists/* &&
            echo libvips \$(pkg-config --modversion vips)" >&2  # stdout is the image's name
        docker commit skerry-linux-build "$VIPS_IMAGE" >/dev/null
        docker rm skerry-linux-build >/dev/null
    fi
    echo "$VIPS_IMAGE"
}

# run <image> <package> <command...>
run() {
    local image=$1 package=$2; shift 2
    local tty=()
    [ -t 0 ] && [ -t 1 ] && tty=(-it)
    echo "== $package ($image): $*" >&2
    docker run --rm ${tty[@]+"${tty[@]}"} ${NET[@]+"${NET[@]}"} -v "$ROOT:/work" -w "/work/$package" "$image" \
        bash -c "$TRUST; exec \"\$@\"" bash "$@"
}

if [ $# -gt 0 ]; then
    package=$1; shift
    [ -d "$package" ] || { echo "no package directory $package" >&2; exit 1; }
    [ $# -gt 0 ] || set -- swift test
    image=$IMAGE
    [ "$package" = . ] || image=$(vips_image)
    run "$image" "$package" "$@"
    exit
fi

run "$IMAGE" . swift test
VIPS=$(vips_image)
"$ROOT/scripts/images-package.sh" >/dev/null
# In its own build folder, where `edit` has to point the package at the mounted checkout.
run "$VIPS" .build/skerry-images bash -c '
    swift package --scratch-path .build-linux edit skerry --path /work || true
    swift test --scratch-path .build-linux'
run "$IMAGE" . swift test --traits Server,Database,Content --scratch-path .build-traits
run "$VIPS" Examples/SampleSite swift build
echo "all Linux checks passed" >&2
