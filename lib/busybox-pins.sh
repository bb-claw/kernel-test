#!/bin/bash
# Pinned BusyBox release for the test VMs. Sourced, not executed.
#
# The binaries come from the official "busybox:<version>-musl" image: static,
# same release and same configuration on all four architectures. busybox.net
# itself has no recent binaries for arm64 or riscv64.
#
# To bump: change the version, then take the layer digest of each platform from
# the image manifest and the checksum of bin/busybox inside that layer.
# lib/download-busybox.sh refuses anything that does not match.

# shellcheck disable=SC2034  # used by the scripts that source this file
BUSYBOX_VERSION="1.38.0"

# busybox_pin <arch> — prints "<layer sha256> <binary sha256>".
busybox_pin() {
    case "$1" in
        x86_64) printf '%s %s' 2013d9003084f2b08cdcfc2acfdee4905f1bdf086ba87b5e16637e92443bbc4d \
                               3d366d1a2e500f188f0fe72e5fa2020db800c3f1654c697e55026c565f642a42 ;;
        i386)   printf '%s %s' 07b958fb901625b82be1ed7ce126b5df7a8033073325abfb87e546f8d0fc5564 \
                               6d3cc09208ccf592a21e6d03f353681c41b1d292cee04e8df514ad724ecc0dc0 ;;
        arm64)  printf '%s %s' 523ebb5396d2ad5e8c1606b9aea39c3d6ac9f387ae8e02d9e43f3af24f31a193 \
                               5e7dbd6f1eb96897f6cb4765a4b581e6264815e2786ad842bfe3ed6bfad393bd ;;
        riscv)  printf '%s %s' 234941fd6c7e1a3db623a0c4bbd04359506085f400f3465ca39da4dbbf5dda47 \
                               0a1bad9f58269544f3760571e9ddb6b853979e4a359e3c0d89d57a68ba7181f0 ;;
        *)      printf 'Unsupported arch for BusyBox: %s\n' "$1" >&2; return 1 ;;
    esac
}

# busybox_verify <arch> <file> — true when <file> is the pinned binary.
busybox_verify() {
    local pin
    pin=$(busybox_pin "$1") || return 1
    [[ -f $2 ]] && printf '%s  %s\n' "${pin#* }" "$2" | sha256sum --check --status 2>/dev/null
}
