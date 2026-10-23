#!/bin/bash
# Runs the packages in the swift:6.4 Linux image, the environment of the Linux half of the
# phase 2 gate. Works where download.swift.org is blocked: the toolchain comes from Docker Hub,
# packages from GitHub and libvips from the Ubuntu mirrors.
#
#   ./scripts/linux.sh                                  # the default checks below
#   ./scripts/linux.sh swift-astro-images swift test --filter Libvips
#   ./scripts/linux.sh swift-astro bash                 # a shell in the package
#
# Default checks, as GitHub CI runs them:
#   swift-astro         swift test, in plain swift:6.4 (no libvips installed)
#   swift-astro-images  swift test, with libvips
#   swift-astro-server  swift build, with libvips
#
# Behind an HTTPS proxy (HTTPS_PROXY set), containers use the host network, since the proxy
# may listen on loopback only, and trust CA_BUNDLE (default /root/.ccr/ca-bundle.crt).
#
# IMAGE (default swift:6.4) is the base; the libvips image, swift-astro-linux:6.4, is built
# from it once and reused. REBUILD=1 rebuilds it.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
IMAGE=${IMAGE:-swift:6.4}
VIPS_IMAGE=swift-astro-linux:${IMAGE#*:}
CA_BUNDLE=${CA_BUNDLE:-/root/.ccr/ca-bundle.crt}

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
        docker rm -f swift-astro-linux-build >/dev/null 2>&1 || true
        docker run --name swift-astro-linux-build "${NET[@]}" "$IMAGE" bash -c "$TRUST
            apt-get update -qq &&
            DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libvips-dev >/dev/null &&
            rm -rf /var/lib/apt/lists/* &&
            echo libvips \$(pkg-config --modversion vips)"
        docker commit swift-astro-linux-build "$VIPS_IMAGE" >/dev/null
        docker rm swift-astro-linux-build >/dev/null
    fi
    echo "$VIPS_IMAGE"
}

# run <image> <package> <command...>
run() {
    local image=$1 package=$2; shift 2
    local tty=()
    [ -t 0 ] && [ -t 1 ] && tty=(-it)
    echo "== $package ($image): $*" >&2
    docker run --rm "${tty[@]}" "${NET[@]}" -v "$ROOT:/work" -w "/work/$package" "$image" \
        bash -c "$TRUST; exec \"\$@\"" bash "$@"
}

if [ $# -gt 0 ]; then
    package=$1; shift
    [ -d "$package" ] || { echo "no package directory $package" >&2; exit 1; }
    [ $# -gt 0 ] || set -- swift test
    image=$IMAGE
    [ "$package" = swift-astro ] || image=$(vips_image)
    run "$image" "$package" "$@"
    exit
fi

run "$IMAGE" swift-astro swift test
VIPS=$(vips_image)
run "$VIPS" swift-astro-images swift test
run "$VIPS" swift-astro-server swift build
echo "all Linux checks passed" >&2
