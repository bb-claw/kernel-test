#!/bin/bash
# KT-012 — make bisect and make kconfig-build work with per-config initramfs.
#
# CAPs: cap.config.bisect
#
# Runs the real scripts in a copy of the repo with fake kernel, build and VM
# steps. The fake VM boots only with an initramfs for its own (config, arch), and
# fails to boot when the config contains CONFIG_BAD=y.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
tmpdir; WORK="$_LAST_TMPDIR"
SHA=$(printf 'a%.0s' {1..64})

# ── Fake repo, kernel tree and tools ─────────────────────────────────────────
F="$WORK/repo"
mkdir -p "$F/lib" "$F/scripts" "$F/configs" "$WORK/bin" "$WORK/linux/scripts" "$WORK/linux/drivers/foo"
cp "$REPO/lib/common.sh" "$F/lib/"
cp "$REPO"/scripts/{config-bisect,build-kconfig,kconfig-enumerate}.sh "$F/scripts/"
echo 'CONFIG_BOOTABLE=y' | tee "$F/configs/rand500config.config" > "$F/configs/randkconfigconfig.config"
printf 'config FOO_ONE\nconfig BAD\n' > "$WORK/linux/drivers/foo/Kconfig"

cat > "$WORK/bin/make" <<'S'
#!/bin/bash
for a in "$@"; do case $a in O=*) o=${a#O=};; esac; done
[[ ${!#} == tinyconfig ]] && echo CONFIG_TINY=y > "$o/.config"
exit 0
S
cat > "$WORK/linux/scripts/config" <<'S'
#!/bin/bash
f=$2; shift 2
while [[ $# -gt 0 ]]; do echo "$2=y" >> "$f"; shift 2; done
S
cat > "$F/lib/build.sh" <<'S'
#!/bin/bash
d="$BUILD_DIR/$1-$2"; mkdir -p "$d"; rm -f "$d/vm.status"; cp "$SEED_CONFIG" "$d/.config"
st=PASS
if [[ -n ${FAKE_NO_BUILD:-} ]] && grep -q "$FAKE_NO_BUILD" "$d/.config"; then st=FAIL; fi
echo "STATUS=$st" > "$d/build.status"; [[ $st == PASS ]]
S
cat > "$F/lib/initramfs.sh" <<'S'
#!/bin/bash
[[ -z ${FAKE_NO_INITRAMFS:-} && $# -eq 2 ]] || { echo "usage: initramfs.sh <config> <arch>" >&2; exit 1; }
grep -q TINY "$BUILD_DIR/$1-$2/.config" || { echo "kernel not built yet" >&2; exit 1; }
: > "$BUILD_DIR/initramfs-$1-$2.cpio.gz"
S
cat > "$F/lib/vm.sh" <<'S'
#!/bin/bash
d="$BUILD_DIR/$1-$2"; b=PASS
[[ -f $BUILD_DIR/initramfs-$1-$2.cpio.gz ]] || b=FAIL
grep -q '^CONFIG_BAD=y' "$d/.config" && b=FAIL
echo "BOOT=$b" > "$d/vm.status"; [[ $b == PASS ]]
S
chmod +x "$WORK/bin/make" "$WORK/linux/scripts/config" "$F"/lib/*.sh

# run SCRIPT VAR=VALUE... — sets OUT and RC.
run() {
    local s="$1"; shift
    rm -rf "$F/bisect" "$F/build" "$WORK/data"
    mkdir -p "$F/build"
    RC=0
    OUT=$(cd "$F" && env PATH="$WORK/bin:$PATH" KERNEL_TREE="$WORK/linux" BUILD_DIR=build \
        DATA_REPO="$WORK/data" ARCHS_ALL="x86_64 i386 arm64 riscv" "$@" "scripts/$s" 2>&1) || RC=$?
}
# archived TYPE OPTION... — a fake archived config; prints its path.
archived() {
    local f="$WORK/kconfig-rand500config-x86_64-v7.4-rc5-$SHA-$1.config"; shift
    printf 'CONFIG_%s=y\n' TINY BOOTABLE "$@" > "$f"
    printf '%s' "$f"
}
BOOT=$(archived BOOT_FAIL-timeout A1 A2 A3 BAD C1 C2)

# ── make bisect ──────────────────────────────────────────────────────────────
begin_test "bisect finds the option that breaks the boot"
run config-bisect.sh CONFIG_FILE="$BOOT"
assert_eq "$RC" 0 "exit 0"
assert_contains "$OUT" "Responsible option:  CONFIG_BAD=y" "names the option"

begin_test "the minimal config goes to the archive in the data repo"
n=$(find "$WORK/data/configs/archive_failed" -name "*-BOOT_FAIL-timeout-bisect-from-$SHA.config" 2>/dev/null | wc -l)
assert_eq "$n" 1 "archived once"
if [[ -e $F/configs/archive_failed ]]; then fail "written into the harness repo"; else pass "not in the harness repo"; fi

begin_test "a missing initramfs is an error, not a boot failure"
run config-bisect.sh CONFIG_FILE="$BOOT" FAKE_NO_INITRAMFS=1
assert_eq "$RC" 1 "exit 1"
assert_contains "$OUT" "Could not build the initramfs" "names the reason"
assert_not_contains "$OUT" "Baseline (tinyconfig+bootability) already fails" "kernel is not blamed"

begin_test "a kernel that does not compile is not a healthy boot"
run config-bisect.sh CONFIG_FILE="$BOOT" FAKE_NO_BUILD=CONFIG_TINY
assert_eq "$RC" 1 "baseline: exit 1"
assert_contains "$OUT" "Baseline kernel does not build" "baseline: names the reason"
run config-bisect.sh CONFIG_FILE="$BOOT" FAKE_NO_BUILD=CONFIG_BAD
assert_eq "$RC" 1 "archived config: exit 1"
assert_contains "$OUT" "Archived config does not build" "archived config: names the reason"
assert_not_contains "$OUT" "may already be fixed" "archived config: not called fixed"

begin_test "failure types that bisect cannot check are refused at once"
for t in TEST_FAIL-1-of-52 KUNIT_FAIL-2; do
    run config-bisect.sh CONFIG_FILE="$(archived "$t" A1 A2)"
    assert_eq "$RC" 1 "$t: exit 1"
    assert_contains "$OUT" "only BOOT_FAIL, BUILD_FAIL and BUILD_TIMEOUT" "$t: says what is supported"
done

begin_test "build failures are still bisected, without an initramfs"
run config-bisect.sh CONFIG_FILE="$(archived BUILD_FAIL A1 A2 BAD C1)" FAKE_NO_BUILD=CONFIG_BAD FAKE_NO_INITRAMFS=1
assert_eq "$RC" 0 "exit 0"
assert_contains "$OUT" "Responsible option:  CONFIG_BAD=y" "names the option"

# ── make kconfig-build ───────────────────────────────────────────────────────
begin_test "kconfig-build boots every option with its own initramfs"
run build-kconfig.sh SUBSYSTEM=foo ARCHS="x86_64 riscv"
assert_eq "$RC" 1 "exit 1, one option is bad"
assert_contains "$OUT" "PASS=2 FAIL=2 SKIP=0" "good option passes and bad one fails on both arches"

begin_test "kconfig-build stops when the initramfs cannot be built"
run build-kconfig.sh SUBSYSTEM=foo ARCHS=x86_64 FAKE_NO_INITRAMFS=1
assert_eq "$RC" 1 "exit 1"
assert_contains "$OUT" "Could not build the initramfs" "names the reason"

# ── Contract with the real lib/initramfs.sh ──────────────────────────────────
begin_test "every caller passes config and arch"
assert_exit1 "initramfs.sh refuses a single argument" \
    env BUILD_DIR="$WORK" CACHE_DIR="$WORK" bash "$REPO/lib/initramfs.sh" x86_64 2>/dev/null
hits=$(cd "$REPO" && grep -nE 'lib/initramfs\.sh' Makefile lib/*.sh scripts/*.sh \
    | grep -vE ':[0-9]+:[[:space:]]*#' | grep -vE 'initramfs\.sh"? [^ >]+ "?\$' || true)
assert_eq "$hits" "" "no caller with one argument"

finish
