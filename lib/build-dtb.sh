#!/bin/bash
# Build the device trees of an already built (config, arch) pair.
# Usage: build-dtb.sh <config> <arch>
#
# Must use the toolchain of the kernel build. With another linker, Kbuild rewrites
# .config (LD_IS_LLD -> LD_IS_BFD, ...), and report.sh then finds a config that does not
# match the recorded CONFIG_SHA256: MISMATCH, overall result FAIL.
set -euo pipefail
. "$(dirname "$0")/common.sh"

CONFIG=${1:?usage: build-dtb.sh <config> <arch>}
ARCH=${2:?usage: build-dtb.sh <config> <arch>}
require_env KERNEL_TREE BUILD_DIR

OUT_DIR=$(realpath -m "$BUILD_DIR/$CONFIG-$ARCH")
[[ -f "$OUT_DIR/.config" ]] || die "No kernel build in $OUT_DIR"

GCC=${GCC:-gcc}
CROSS_COMPILE=$(arch_cross_compile "$ARCH")
KERNEL_CC="$GCC"
[[ -z $CROSS_COMPILE ]] || KERNEL_CC="${CROSS_COMPILE}gcc"

make_args=(-C "$KERNEL_TREE" O="$OUT_DIR" ARCH="$ARCH" CC="ccache $KERNEL_CC" HOSTCC="ccache $GCC")
[[ -z $CROSS_COMPILE ]] || make_args+=(CROSS_COMPILE="$CROSS_COMPILE")

# build.sh records the linker it really used; do not detect it again.
if grep -qx 'LINKER=lld' "$OUT_DIR/build.status" 2>/dev/null; then
    make_args+=(LD=ld.lld)
    if command -v llvm-objcopy >/dev/null 2>&1; then make_args+=(OBJCOPY=llvm-objcopy); fi
fi

sha_before=$(sha256sum < "$OUT_DIR/.config")
rc=0
make "${make_args[@]}" dtbs > "$OUT_DIR/dtbs.log" 2>&1 || rc=$?
[[ $rc -eq 0 ]] || warn "DTB build failed — see $OUT_DIR/dtbs.log"
[[ $(sha256sum < "$OUT_DIR/.config") == "$sha_before" ]] \
    || warn "DTB build changed .config — the report will show a config MISMATCH"
exit "$rc"
