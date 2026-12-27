#!/bin/bash
# CI test for the DTB step of make hw-deploy (lib/build-dtb.sh): it must use the linker of
# the kernel build. Otherwise Kbuild rewrites .config and the report says MISMATCH.
# Uses a fake kernel tree that records LD in .config, as Kbuild does.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

tmpdir; T="$_LAST_TMPDIR"
mkdir -p "$T/linux" "$T/bin"
cat > "$T/linux/Makefile" <<'MK'
VERSION = 7
PATCHLEVEL = 3
SUBLEVEL = 0
EXTRAVERSION =
dtbs:
	@echo "CC=$(CC) CROSS_COMPILE=$(CROSS_COMPILE) OBJCOPY=$(OBJCOPY)"
	@test -z "$(FAKE_DTB_FAIL)"
	@if [ "$(LD)" = ld.lld ]; then echo CONFIG_LD_IS_LLD=y; else echo CONFIG_LD_IS_BFD=y; fi > $(O)/.config
	@mkdir -p $(O)/arch/riscv/boot/dts && echo dtb > $(O)/arch/riscv/boot/dts/board.dtb
MK
printf '#!/bin/sh\nexit 0\n' > "$T/bin/llvm-objcopy"
chmod +x "$T/bin/llvm-objcopy"

# deploy <case> <linker> — run make hw-deploy on a finished build made with <linker>
deploy() {
    B="$T/$1/x-riscv"
    mkdir -p "$B/arch/riscv/boot"
    echo image > "$B/arch/riscv/boot/Image"
    echo initramfs > "$T/$1/initramfs-x-riscv.cpio.gz"
    if [[ $2 == lld ]]; then echo CONFIG_LD_IS_LLD=y; else echo CONFIG_LD_IS_BFD=y; fi > "$B/.config"
    printf 'STATUS=PASS\nLINKER=%s\n' "$2" > "$B/build.status"
    BEFORE=$(cat "$B/.config")
    OUT=$(PATH="$T/bin:$PATH" make -C "$REPO" hw-deploy KERNEL_TREE="$T/linux" BUILD_DIR="$T/$1" \
        TFTP_DIR="$T/$1/tftp" BOARD_CONFIG=x BOARD_ARCH=riscv BOARD_DTB=board 2>&1) || true
}

for linker in lld bfd; do
    begin_test "hw-deploy-$linker"
    deploy "$linker" "$linker"
    assert_eq "$(cat "$B/.config")" "$BEFORE" ".config unchanged after a $linker build"
    assert_file_exists "$T/$linker/tftp/vf2.dtb" "DTB deployed"
    assert_contains "$(cat "$B/dtbs.log")" "CC=ccache riscv64-linux-gnu-gcc CROSS_COMPILE=riscv64-linux-gnu-" \
        "cross compiler of the kernel build"
    assert_not_contains "$OUT" "WARN" "no warning"
done

begin_test "hw-deploy-objcopy"
assert_contains "$(cat "$T/lld/x-riscv/dtbs.log")" "OBJCOPY=llvm-objcopy" "llvm-objcopy with lld"
assert_not_contains "$(cat "$T/bfd/x-riscv/dtbs.log")" "OBJCOPY=llvm-objcopy" "not with bfd"

begin_test "hw-deploy-dtb-failure"
FAKE_DTB_FAIL=1 deploy broken lld
assert_contains "$OUT" "DTB build failed" "a failed DTB build is reported"
assert_file_exists "$T/broken/tftp/Image" "kernel still deployed"

finish
