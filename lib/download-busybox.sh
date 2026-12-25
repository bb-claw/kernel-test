#!/bin/bash
# Download the pinned static BusyBox binary for one or more architectures.
# Usage: download-busybox.sh <arch>...   (arch = x86_64 | i386 | arm64 | riscv)
#
# Writes to CACHE_DIR:
#   busybox-<arch>          the binary, checksum-verified
#   busybox-<arch>.applets  its command names, one per line (the build host
#                           cannot run arm64/riscv binaries to ask for them)
# Idempotent: a cached binary with the right checksum is kept, so a version bump
# or a damaged file triggers a new download and offline hosts keep working.
#
# BUSYBOX_REGISTRY / BUSYBOX_AUTH_URL point to a mirror; BUSYBOX_AUTH_URL=''
# skips the token request.
set -euo pipefail
. "$(dirname "$0")/common.sh"
. "$(dirname "$0")/busybox-pins.sh"

[[ $# -gt 0 ]] || die "usage: download-busybox.sh <arch>..."
CACHE_DIR=${CACHE_DIR:-cache}
REGISTRY=${BUSYBOX_REGISTRY:-https://registry-1.docker.io/v2/library/busybox}
AUTH_URL=${BUSYBOX_AUTH_URL-https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/busybox:pull}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
TOKEN=''

fetch() {
    curl -fsSL --retry 3 --connect-timeout 20 --max-time 300 "$@"
}

download_one() {
    local arch="$1" dest="$CACHE_DIR/busybox-$1" pin layer
    pin=$(busybox_pin "$arch") || die "Unsupported arch for BusyBox: $arch"
    layer=${pin% *}

    if busybox_verify "$arch" "$dest" && [[ -x $dest && -s $dest.applets ]]; then
        info "busybox-$arch $BUSYBOX_VERSION already cached: $dest"
        return
    fi
    command -v curl > /dev/null || die "curl not found — cannot download BusyBox"
    info "Downloading busybox-$arch $BUSYBOX_VERSION..."

    # The registry wants an anonymous token even for public images.
    if [[ -n $AUTH_URL && -z $TOKEN ]]; then
        TOKEN=$(fetch "$AUTH_URL" | sed -n 's/.*"token" *: *"\([^"]*\)".*/\1/p') || true
        [[ -n $TOKEN ]] || die "Download failed: no registry token from ${AUTH_URL%%\?*} — check network"
    fi
    fetch ${TOKEN:+-H "Authorization: Bearer $TOKEN"} -o "$WORK/layer.tgz" "$REGISTRY/blobs/sha256:$layer" \
        || die "Download failed: $REGISTRY (busybox-$arch) — check network"
    printf '%s  %s\n' "$layer" "$WORK/layer.tgz" | sha256sum --check --status \
        || die "Checksum mismatch for the busybox-$arch archive — refusing to use it"

    # Every command is a hard link to one file, and only the first entry carries
    # the data, so unpack bin/ completely.
    rm -rf "${WORK:?}/root"; mkdir "$WORK/root"
    tar -xzf "$WORK/layer.tgz" -C "$WORK/root" bin
    busybox_verify "$arch" "$WORK/root/bin/busybox" \
        || die "Checksum mismatch for busybox-$arch — refusing to use it"

    # Same-directory rename: an interrupted run never leaves a partial binary.
    mkdir -p "$CACHE_DIR"
    (cd "$WORK/root/bin" && ls) | grep -vx 'busybox' > "$dest.applets.tmp"
    install -m 755 "$WORK/root/bin/busybox" "$dest.tmp"
    mv "$dest.applets.tmp" "$dest.applets"
    mv "$dest.tmp" "$dest"
    info "Cached: $dest"
}

for a in "$@"; do
    download_one "$a"
done
