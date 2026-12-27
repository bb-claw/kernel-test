#!/bin/bash
# CI test: make hw / hw-full / hw-deploy must not put an old kernel on the board after a
# failed build. No board and no kernel tree needed.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

tmpdir; T="$_LAST_TMPDIR"

# ── Order of the steps: a stub replaces the sub-makes and logs their targets ──

cat > "$T/submake" <<'SH'
#!/bin/bash
for a in "$@"; do
    case "$a" in *=*) ;; *) echo "$a" >> "$STUB_LOG"; [[ $a != "${STUB_FAIL:-}" ]] || exit 1 ;; esac
done
SH
chmod +x "$T/submake"

# steps <target> <failing step> — set STEPS and RC
steps() {
    : > "$T/log"; RC=0
    STUB_LOG="$T/log" STUB_FAIL="$2" make -C "$REPO" "$1" MAKE="$T/submake" BUILD_DIR="$T/build" \
        BOARD_CONFIG=x BOARD_ARCH=riscv >/dev/null 2>&1 || RC=$?
    STEPS=$(paste -sd' ' "$T/log")
}

# old_results — leave the status files of an earlier, successful run
old_results() {
    mkdir -p "$T/build/x-riscv"
    echo STATUS=PASS > "$T/build/x-riscv/build.status"
    echo BOOT=PASS > "$T/build/x-riscv/vm.status"
}
assert_old_results_gone() {
    assert_eq "$(find "$T/build/x-riscv" -name '*.status')" "" "results of the earlier run removed"
}

begin_test "hw-steps"
steps hw none
assert_eq "$STEPS" "build programs initramfs hw-deploy hw-test report" "all steps after a good build"
assert_eq "$RC" 0 "exit 0"
old_results
steps hw build
assert_old_results_gone
assert_eq "$STEPS" "build report" "failed build: board skipped, report written"
assert_ne "$RC" 0 "failed build: exit non-zero"
steps hw programs
assert_eq "$STEPS" "build programs initramfs hw-deploy hw-test report" "failed programs: tests skip, run goes on"
steps hw initramfs
assert_eq "$STEPS" "build programs initramfs report" "failed initramfs: board skipped"
assert_ne "$RC" 0 "failed initramfs: exit non-zero"
steps hw hw-deploy
assert_eq "$STEPS" "build programs initramfs hw-deploy report" "failed deploy: board skipped"

begin_test "hw-full-steps"
old_results
steps hw-full build
assert_old_results_gone
assert_eq "$STEPS" "fetch build programs initramfs test hw-deploy hw-test report" "another config may fail"
assert_ne "$RC" 0 "exit non-zero"
steps hw-full hw-deploy
assert_eq "$STEPS" "fetch build programs initramfs test hw-deploy report" "failed deploy: board skipped"

# ── hw-deploy itself ──────────────────────────────────────────────────────────

# deploy — run the real make hw-deploy on $T/build; set OUT and RC
deploy() {
    RC=0
    OUT=$(make -C "$REPO" hw-deploy BUILD_DIR="$T/build" TFTP_DIR="$T/tftp" KERNEL_TREE="$T/none" \
        BOARD_CONFIG=x BOARD_ARCH=riscv BOARD_DTB=board 2>&1) || RC=$?
}
mkdir -p "$T/build/x-riscv/arch/riscv/boot" "$T/tftp"
echo new > "$T/build/x-riscv/arch/riscv/boot/Image"
echo new > "$T/build/x-riscv/arch/riscv/boot/board.dtb"
echo new > "$T/build/initramfs-x-riscv.cpio.gz"

for status in FAIL INFRA_FAIL TIMEOUT none; do
    begin_test "hw-deploy-$status"
    echo old > "$T/tftp/Image"
    rm -f "$T/build/x-riscv/build.status"
    [[ $status == none ]] || echo "STATUS=$status" > "$T/build/x-riscv/build.status"
    deploy
    assert_ne "$RC" 0 "exit non-zero"
    assert_contains "$OUT" "no successful build" "reason given"
    assert_eq "$(cat "$T/tftp/Image")" old "TFTP directory unchanged"
done

echo STATUS=PASS > "$T/build/x-riscv/build.status"
begin_test "hw-deploy-pass"
deploy
assert_eq "$RC" 0 "exit 0"
assert_eq "$(cat "$T/tftp/Image" "$T/tftp/initramfs-riscv.cpio.gz" "$T/tftp/vf2.dtb" | paste -sd' ')" \
    "new new new" "kernel, initramfs and DTB deployed"

begin_test "hw-deploy-missing-files"
mv "$T/build/initramfs-x-riscv.cpio.gz" "$T/saved"
deploy
assert_ne "$RC" 0 "no initramfs: exit non-zero"
mv "$T/saved" "$T/build/initramfs-x-riscv.cpio.gz"; rm "$T/build/x-riscv/arch/riscv/boot/Image"
deploy
assert_ne "$RC" 0 "no kernel: exit non-zero"

finish
