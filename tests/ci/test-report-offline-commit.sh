#!/bin/bash
# lib/report.sh must commit the report also when the remote of the data repo is not reachable,
# and must not commit after a merge conflict. Uses real git with a local remote.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

# setup — data repo with a remote that is one commit ahead (other.txt)
setup() {
    setup_kernel_tree; setup_data_repo
    tmpdir; REMOTE="$_LAST_TMPDIR/remote.git"; local other="$_LAST_TMPDIR/other"
    git clone -q --bare "$DATA_REPO" "$REMOTE"
    git -C "$DATA_REPO" remote add origin "$REMOTE"
    git -C "$DATA_REPO" fetch -q
    git -C "$DATA_REPO" branch -q -u origin/main
    git clone -q "$REMOTE" "$other"
    echo theirs > "$other/other.txt"
    git -C "$other" add other.txt
    git -C "$other" -c user.name=CI -c user.email=test@example.com commit -q -m "other machine"
    git -C "$other" push -q origin main 2>/dev/null

    tmpdir; BDIR="$_LAST_TMPDIR"
    mkdir "$BDIR/tinyconfig-x86_64"
    echo CONFIG_FAKE=y > "$BDIR/tinyconfig-x86_64/.config"
    printf 'STATUS=PASS\nSTART_TIME=2026-01-01T10:00:00Z\nDURATION=30\nCONFIG_SHA256=%s\nKERNEL_TREE=%s\n' \
        "$(sha256sum < "$BDIR/tinyconfig-x86_64/.config" | cut -d' ' -f1)" "$KERNEL_TREE" \
        > "$BDIR/tinyconfig-x86_64/build.status"
    printf 'BOOT=PASS\nTESTS_PASS=5\nTESTS_FAIL=0\nTESTS_TOTAL=5\nKUNIT_PASS=0\nKUNIT_FAIL=0\nSTART_TIME=2026-01-01T10:00:30Z\nDURATION=10\n' \
        > "$BDIR/tinyconfig-x86_64/vm.status"
    touch "$BDIR/tinyconfig-x86_64/build.log"
}

# report — run report.sh; sets OUT, RC and LOG
report() {
    RC=0
    OUT=$(BUILD_DIR="$BDIR" CONFIGS=tinyconfig ARCHS=x86_64 BUILD_ONLY_CONFIGS=randconfig \
        RUN_STAMP=2026-01-01T10:00:00Z LABEL=mainline GCC=gcc TIMEOUT=360 \
        "$REPO/lib/report.sh" 2>&1) || RC=$?
    LOG=$(git -C "$DATA_REPO" log --format=%s)
}

begin_test "offline"
setup
git -C "$DATA_REPO" remote set-url origin "$REMOTE.gone"
report
assert_eq "$RC" 0 "exit 0 for a passed run"
assert_contains "$OUT" "committing the report locally only" "warning shown"
assert_contains "$LOG" "chore(report)" "report committed"
assert_eq "$(git -C "$DATA_REPO" status --porcelain)" "" "nothing left uncommitted"

begin_test "online-again"
git -C "$DATA_REPO" remote set-url origin "$REMOTE"
rm -rf "$BDIR/.report-extended-phase"
echo '# next run' >> "$BDIR/tinyconfig-x86_64/build.log"
report
assert_eq "$RC" 0 "exit 0"
assert_contains "$LOG" "other machine" "local and remote commits are merged"

begin_test "online"
setup
report
assert_eq "$RC" 0 "exit 0"
assert_not_contains "$OUT" "locally only" "no warning"
assert_contains "$LOG" "other machine" "remote commit pulled first"
assert_contains "$LOG" "chore(report)" "report committed"

begin_test "merge-conflict"
setup
echo ours > "$DATA_REPO/other.txt"
git -C "$DATA_REPO" add other.txt
git -C "$DATA_REPO" commit -q -m "same file here"
report
assert_ne "$RC" 0 "exit non-zero"
assert_not_contains "$LOG" "chore(report)" "no commit into a half-merged repo"

finish
