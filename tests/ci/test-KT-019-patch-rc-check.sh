#!/bin/bash
# KT-019 — make patch-rc checks own patches on stable-rc releases and counts the good ones.
#
# CAPs: cap.patch.rc-check
#
# Runs the real script in a copy of the repo with small git repositories instead of kernels. The
# "bug" is the line BUG in drivers/foo.c, the patch removes it. Fake build and VM steps read
# drivers/vm.txt: "fail:<test>" lets that VM test fail, "nobuild" breaks the build, "noharness" the VM.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
setup_git_stub
tmpdir; W="$_LAST_TMPDIR"
F="$W/repo" UP="$W/upstream" DEV="$W/linux-dev" NOTES="$W/linux-dev/.work"
mkdir -p "$F/lib" "$F/scripts" "$W/home"
cp "$REPO/lib/common.sh" "$F/lib/"
cp "$REPO/scripts/patch-rc.sh" "$F/scripts/"

cat > "$F/lib/build.sh" <<'S'
#!/bin/bash
d="$BUILD_DIR/$1-$2"; mkdir -p "$d"; echo "built $KERNEL_TREE" > "$d/build.log"
echo "$KERNEL_TREE $PWD/$BUILD_DIR $CCACHE_DIR" >> "$CALLS"
if grep -qx nobuild "$KERNEL_TREE/drivers/vm.txt"; then echo STATUS=FAIL > "$d/build.status"; exit 1; fi
echo STATUS=PASS > "$d/build.status"; cp "$KERNEL_TREE/drivers/vm.txt" "$d/vm.txt"
S
printf '#!/bin/bash\n' > "$F/lib/initramfs.sh"
cat > "$F/lib/vm.sh" <<'S'
#!/bin/bash
d="$BUILD_DIR/$1-$2"; echo "console" > "$d/dmesg.txt"
grep -qx noharness "$d/vm.txt" && exit 1
bad=$(sed -n 's/^fail://p' "$d/vm.txt" | tr '\n' ' ' | sed 's/ $//'); n=$(wc -w <<< "$bad")
printf 'BOOT=PASS\nTESTS_TOTAL=52\nTESTS_PASS=%d\nTESTS_FAIL=%d\nKUNIT_FAIL=0\n' $((52 - n)) "$n" > "$d/vm.status"
[[ -z $bad ]] || echo "FAILED_TESTS=$bad" >> "$d/vm.status"
[[ -z $bad ]]
S
chmod +x "$F"/lib/*.sh

# ── Fake upstream and patch tree ─────────────────────────────────────────────
# source_files DIR SUBLEVEL EXTRAVERSION [BUG-LINE] [VM-LINE]
source_files() {
    mkdir -p "$1/drivers"
    printf 'VERSION = 7\nPATCHLEVEL = %s\nSUBLEVEL = %s\nEXTRAVERSION = %s\n' "${2%.*}" "${2#*.}" "$3" > "$1/Makefile"
    printf 'one\ntwo\n%s\nfour\nfive\n' "${4-BUG}" > "$1/drivers/foo.c"
    printf '%s\n' "${5:-ok}" > "$1/drivers/vm.txt"
}
# rc 3.11 -rc1 [BUG-LINE] [VM-LINE] — push a new state to linux-7.<series>.y
rc() {
    git -C "$UP" checkout -q -B "linux-7.${1%.*}.y"
    source_files "$UP" "$@"
    git -C "$UP" add -A
    git -C "$UP" commit -q --allow-empty -m "Linux 7.$1$2"
}
git init -q --initial-branch=main "$UP"
rc 3.10 ''
git init -q --initial-branch=main "$DEV"
source_files "$DEV" 4.0 ''
git -C "$DEV" add -A; git -C "$DEV" commit -q -m base
git -C "$DEV" checkout -q -b fix/foo
# patch TEXT — make the patch on fix/foo replace BUG with TEXT
patch() {
    git -C "$DEV" reset -q --hard main
    sed -i "s/^BUG$/$1/" "$DEV/drivers/foo.c"
    git -C "$DEV" commit -q -am "${2:-foo: fix the bug}"
}
patch fixed
# topic NAME [CONF-LINE...]
topic() {
    mkdir -p "$NOTES/$1"
    { echo "# comment"; echo "BRANCH=fix/foo"; printf '%s\n' "${@:2}"; } > "$NOTES/$1/rc-check.conf"
    cat > "$NOTES/$1/rc-repro.sh" <<'S'
[[ -n $JOBS && ! -e $2 ]] || exit 3
if grep -qx broken "$1/drivers/foo.c"; then echo "compiler missing"; exit 1; fi
if grep -qx BUG "$1/drivers/foo.c"; then echo "BUG: yes"; exit 7; else echo "BUG: no"; fi
S
}
# run CMD [VAR=VALUE...] — sets OUT and RC
run() {
    local c="$1"; shift
    RC=0
    : > "$W/calls"
    OUT=$(env HOME="$W/home" CALLS="$W/calls" PATCH_TREE="$DEV" DATA_REPO="$DATA_REPO" PATCH_RC_CACHE="$W/cache" \
        STABLE_RC_URL="file://$UP" "$@" "$F/scripts/patch-rc.sh" "$c" 2>&1) || RC=$?
}
fresh() { setup_data_repo; rm -rf "$NOTES"; patch fixed; topic foo "$@"; }
result() { sed -n "s/^$2=//p" "$DATA_REPO/patches/foo/$1/result.txt"; }
no_file() { if [[ -e $1 ]]; then fail "$2"; else pass "$2"; fi; }

# ── Scenario: a good rc is counted ───────────────────────────────────────────
begin_test "good-rc-is-counted"
fresh
run status
assert_eq "$RC" 0 "status without results: exit 0"
assert_contains "$OUT" "0 of 3 good rcs   NOT READY, needs 3 more" "starts at 0"
rc 3.11 -rc1; run check
assert_eq "$RC" 0 "exit 0"
assert_eq "$(result v7.3.11-rc1 RESULT)" GOOD "stored as good"
assert_eq "$(result v7.3.11-rc1 VM)" "x86_64 52/52" "VM result stored"
rc 3.12 -rc1; run check
assert_contains "$OUT" "2 of 3 good rcs   NOT READY, needs 1 more" "counts two versions"
rc 3.12 -rc2; run check
assert_contains "$OUT" "2 of 3 good rcs" "-rc2 of the same version does not count again"

begin_test "unchanged-rc-is-not-repeated"
run check
assert_contains "$OUT" "already checked on v7.3.12-rc2" "skipped"
assert_eq "$(wc -l < "$W/calls")" 0 "no build"
run check FORCE=1
assert_ne "$(wc -l < "$W/calls")" 0 "FORCE=1 repeats it"
assert_contains "$OUT" "2 of 3 good rcs" "the count does not grow"

# ── Scenario: ready after three good rcs ─────────────────────────────────────
begin_test "ready-after-three"
rc 4.0 ''; rc 3.13 -rc1; run check
assert_contains "$OUT" "linux-7.4.y is at v7.4, which is not an rc" "a new series without an rc is skipped"
run status
assert_contains "$OUT" "3 of 3 good rcs   READY" "ready"

# ── Scenario: nothing resets the count ───────────────────────────────────────
begin_test "nothing-resets"
git -C "$DEV" commit -q --amend -m "foo: better text"; run status
assert_not_contains "$OUT" "older code" "a new changelog is not new code"
patch repaired; run status
assert_contains "$OUT" "3 of 3 good rcs" "still 3 after a code change"
assert_contains "$OUT" "3 of the good rcs belong(s) to older code" "says so"
patch 'BUG '; sed -i 's/qx BUG/q ^BUG/' "$NOTES/foo/rc-repro.sh"   # a "fix" that does not fix
rc 3.14 -rc1; run check
assert_eq "$RC" 1 "a failed patch: exit 1"
assert_eq "$(result v7.3.14-rc1 RESULT)" FAILED "stored as failed"
assert_contains "$OUT" "3 of 3 good rcs" "still 3 after a failure"
assert_contains "$OUT" "failed on 7.3.14-rc1: the bug still occurs with the patch" "failure stays visible"

# ── Scenario: results are kept and ready for the mail ────────────────────────
begin_test "results-kept"
assert_eq "$(git -C "$DATA_REPO" status --porcelain)" "" "everything is committed"
assert_contains "$(git -C "$DATA_REPO" log --format=%s)" "chore(patches): foo on v7.3.11-rc1: good" "commit message"
assert_file_exists "$DATA_REPO/patches/foo/v7.3.11-rc1/dmesg-with-x86_64.txt" "logs stored"
assert_eq "$(grep -rlE '^(diff --git|\+fixed)' "$DATA_REPO/patches" || true)" "" "the patch is not stored"
T=$(cat "$NOTES/foo/rc-results.txt")
assert_contains "$T" "v7.3.11-rc1    bug            no bug       x86_64 52/52 (older version of this patch)" "table: old code is marked"
assert_contains "$T" "v7.3.14-rc1    bug            bug" "table: failure is shown"

begin_test "private-topic"
fresh PRIVATE=1
run check
no_file "$DATA_REPO/patches" "nothing in the data repo"
assert_eq "$(git -C "$DATA_REPO" rev-list --count HEAD)" 1 "no commit"
assert_file_exists "$NOTES/foo/rc-results/v7.3.14-rc1/result.txt" "result next to the patch notes"
assert_contains "$OUT" "1 of 3 good rcs" "is counted"

begin_test "foreign-staged-files"
fresh
echo x > "$DATA_REPO/other"; git -C "$DATA_REPO" add other; run check
assert_eq "$(git -C "$DATA_REPO" status --porcelain)" "A  other" "other staged files are not committed"

# ── Scenario: an rc without the bug does not count ───────────────────────────
begin_test "not-affected"
fresh
rc 3.15 -rc1 fine; run check
assert_eq "$RC" 0 "exit 0"
assert_contains "$OUT" "0 of 3 good rcs" "not counted"
assert_contains "$OUT" "7.3.15-rc1 not affected" "named"
no_file "$NOTES/foo/rc-results.txt" "no empty table"

begin_test "needs-backport"
rc 3.16 -rc1; sed -i 's/two/other/;s/four/other/' "$UP/drivers/foo.c"; git -C "$UP" commit -qam context; run check
assert_eq "$RC" 0 "exit 0"
assert_contains "$OUT" "7.3.16-rc1 needs backport" "bug there, patch does not apply"
assert_contains "$OUT" "0 of 3 good rcs" "not counted"

# ── Scenario: a broken test is not a result ──────────────────────────────────
begin_test "broken-reproducer"
rc 3.17 -rc1 broken; run check
assert_eq "$RC" 2 "exit 2"
assert_contains "$OUT" "7.3.17-rc1 not tested" "not tested"
assert_not_contains "$OUT" "failed on" "not reported as failed"

begin_test "broken-vm-harness"
rc 3.18 -rc1 BUG noharness; run check
assert_eq "$RC" 2 "exit 2"
assert_eq "$(result v7.3.18-rc1 RESULT)" NOT_TESTED "not tested"

begin_test "broken-rc"
rc 3.19 -rc1 BUG fail:100_net; run check
assert_eq "$RC" 2 "exit 2"
assert_eq "$(result v7.3.19-rc1 RESULT)" RC_BROKEN "same VM failure without the patch"
rc 3.20 -rc1 BUG nobuild; run check
assert_eq "$(result v7.3.20-rc1 RESULT)" RC_BROKEN "does not build without the patch either"

begin_test "patch-breaks-a-vm-test"
echo fail:200_ipc >> "$DEV/drivers/vm.txt"; git -C "$DEV" commit -q -a --amend -m x
rc 3.21 -rc1; run check
assert_eq "$RC" 1 "exit 1"
assert_contains "$OUT" "only with the patch, on x86_64: 200_ipc" "names the test"

begin_test "broken-setup-keeps-a-real-result"
fresh
rc 3.22 -rc1; run check
echo 'echo oops' > "$NOTES/foo/rc-repro.sh"; run check FORCE=1
assert_eq "$RC" 2 "exit 2"
assert_eq "$(result v7.3.22-rc1 RESULT)" GOOD "earlier result kept"

# ── Selection and wrong settings ─────────────────────────────────────────────
begin_test "topic-and-series"
topic bar VM_ARCHS="x86_64 riscv"; rc 2.9 -rc1
run check TOPIC=bar SERIES=7.2
assert_file_exists "$DATA_REPO/patches/bar/v7.2.9-rc1/build-with-riscv.log" "the chosen series, both archs"
no_file "$DATA_REPO/patches/foo/v7.2.9-rc1" "the other topic is not checked"

begin_test "wrong-conf"
topic bad 'X=$(touch '"$W"'/pwned)'; run status
assert_eq "$RC" 2 "exit 2"
assert_contains "$OUT" "unknown key 'X'" "named"
no_file "$W/pwned" "the conf is not executed"
topic bad BRANCH=fix/none; run check TOPIC=bad
assert_eq "$RC" 2 "a missing branch: exit 2"

# ── Scenario: other test results stay untouched ──────────────────────────────
begin_test "isolated"
fresh; run check KERNEL_TREE="$W/other" BUILD_DIR=build CCACHE_DIR="$W/shared"
while read -r tree build ccache; do
    assert_contains "$tree $build $ccache" "$W/cache/patched $W/cache/run/foo/vm-with $W/cache/ccache" "own tree, build and ccache"
done < "$W/calls"
assert_eq "$(git -C "$DEV" status --porcelain -- drivers Makefile)" "" "patch tree unchanged"
no_file "$F/build" "no build folder in the repo"
no_file "$DATA_REPO/reports/v7.3.22-rc1" "no report"

finish
