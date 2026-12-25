#!/bin/bash
# KT-016 — every KUnit suite we ask for runs, or the report says which one does not.
#
# CAPs: cap.build.kunit-suites
#
# Runs the real lib/build.sh with a fake "make" whose olddefconfig drops the options named
# in $DROP, the way Kconfig drops options below a closed menu.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
setup_git_stub
setup_kernel_tree
tmpdir; T="$_LAST_TMPDIR"
mkdir -p "$T/bin"

cat > "$T/bin/make" <<'S'
#!/bin/bash
o=; for a in "$@"; do case $a in O=*) o=${a#O=};; esac; done
[ -n "$o" ] && touch "$o/.config"
case " $* " in *" olddefconfig "*) for d in $DROP; do sed -i "/^CONFIG_$d=/d" "$o/.config"; done;; esac
exit 0
S
for t in ccache gcc riscv64-linux-gnu-gcc; do printf '#!/bin/bash\nexit 0\n' > "$T/bin/$t"; done
chmod +x "$T/bin/"*

# build CONFIG "DROPPED OPTIONS" → $out, $dropped
build() {
    rm -rf "$T/build"
    # build.sh expects a BUILD_DIR relative to the working directory
    (cd "$T" && PATH="$T/bin:$PATH" DROP="$2" USE_LLD=0 GCC=gcc BUILD_DIR=build \
        CACHE_DIR="$T/cache" CCACHE_DIR="$T/cache" RUN_STAMP=2026-01-01T10:00:00Z NO_CONFIG_CACHE=1 \
        bash "$REPO/lib/build.sh" "$1" riscv) > "$T/out" 2>&1 || true
    out=$(cat "$T/out"); dropped=$(sed -n 's/^KUNIT_DROPPED=//p' "$T/build/$1-riscv/build.status")
}

begin_test "a dropped suite is named in the log and in build.status"
for c in kunitconfig kunitnsconfig; do
    build "$c" "SLUB_KUNIT_TEST LINEAR_RANGES_TEST"
    assert_contains "$out" "Build OK" "$c: still builds"
    assert_contains "$out" "KUnit suites missing from this kernel: LINEAR_RANGES_TEST SLUB_KUNIT_TEST" "$c: warning"
    assert_eq "$dropped" "LINEAR_RANGES_TEST SLUB_KUNIT_TEST" "$c: build.status"
done

begin_test "no false alarm"
build kunitconfig ""
assert_eq "$dropped" "" "all suites present"
assert_not_contains "$out" "KUnit suites missing" "no warning"
build kunitconfig "OF_UNITTEST"
assert_eq "$dropped" "" "OF_UNITTEST is no KUnit suite and does not exist on x86"
build tinyconfig "PRINTK"
assert_eq "$dropped" "" "other profiles are not checked"

begin_test "the suites are asked for by their real name, with the menu open"
for f in kunitconfig kunitrandconfig; do
    c=$(cat "$REPO/configs/$f.config")
    assert_contains "$c" "CONFIG_RUNTIME_TESTING_MENU=y" "$f: menu open"
    assert_contains "$c" "CONFIG_LINEAR_RANGES_TEST=y" "$f: real name"
    assert_not_contains "$c" "LINEAR_RANGES_KUNIT_TEST" "$f: old name gone"
done

begin_test "the report shows it"
setup_data_repo
for c in kunitconfig defconfig; do
    mkdir -p "$T/rb/$c-riscv"; touch "$T/rb/$c-riscv/.config" "$T/rb/$c-riscv/build.log"
    printf 'STATUS=PASS\n' > "$T/rb/$c-riscv/build.status"
done
echo "KUNIT_DROPPED=SLUB_KUNIT_TEST" >> "$T/rb/kunitconfig-riscv/build.status"
BUILD_DIR="$T/rb" CONFIGS="kunitconfig defconfig" ARCHS=riscv BUILD_ONLY_CONFIGS=randconfig LABEL=mainline \
    GCC=gcc TIMEOUT=360 RUN_STAMP=2026-01-01T10:00:00Z "$REPO/lib/report.sh" >/dev/null 2>&1 || true
txt=$(cat "$DATA_REPO"/reports/*/summary.txt); html=$(cat "$DATA_REPO"/reports/*/summary.html)
assert_contains "$(grep '^kunitconfig .*PASS' <<< "$txt")" "no KUnit: SLUB_KUNIT_TEST" "text report"
assert_contains "$html" "no KUnit: SLUB_KUNIT_TEST" "HTML report"
assert_not_contains "$(grep '^defconfig .*PASS' <<< "$txt")" "no KUnit" "other rows stay clean"

finish
