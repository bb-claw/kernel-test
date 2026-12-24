#!/bin/bash
# KT-006 — every run is diffed against the right previous run.
#
# CAPs: cap.report.prev-run-pairing
#
# Report dirs are <label>-<series>-<YYYY-MM-DD_HH-MM-SS>-<kver>. The label was
# read back with ${name%%-*}: stable-rc → stable, next / linux-next → mainline,
# so stable-rc runs never got diff-prev and stable runs were diffed against
# stable-rc runs. Each scenario seeds a reports dir with neighbouring runs and
# runs the real lib/report.sh / lib/diff.sh / lib/warnings.sh against it.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
FIXTURES="$REPO/tests/ci/fixtures"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
setup_git_stub
# report.sh renders RUN_STAMP in local time; pin it so the run dir name is fixed.
export TZ=UTC

VMSTATUS="$FIXTURES/reports/mainline-7.2-2026-01-01_10-00-00-v7.2-rc1/vmstatus-tinyconfig-x86_64.txt"

# seed_run NAME — an earlier run that diff.sh can compare against.
seed_run() {
    mkdir -p "$REPORT_DIR/$1"
    cp "$VMSTATUS" "$REPORT_DIR/$1/"
    : > "$REPORT_DIR/$1/warnings-tinyconfig-x86_64.txt"
}

make_build_dir() {
    local out="$1/tinyconfig-x86_64" sha
    mkdir -p "$out"
    sha=$(printf 'CONFIG_FAKE=y\n' | sha256sum | cut -d' ' -f1)
    printf 'STATUS=PASS\nSTART_TIME=2026-01-05T10:00:00Z\nDURATION=30\nCONFIG_SHA256=%s\nKERNEL_TREE=%s\n' \
        "$sha" "$KERNEL_TREE" > "$out/build.status"
    printf 'CONFIG_FAKE=y\n' > "$out/.config"
    printf 'BOOT=PASS\nTESTS_PASS=5\nTESTS_FAIL=0\nTESTS_TOTAL=5\nKUNIT_PASS=0\nKUNIT_FAIL=0\nSTART_TIME=2026-01-05T10:00:30Z\nDURATION=10\n' \
        > "$out/vm.status"
    : > "$out/build.log"
}

# run_report LABEL — run lib/report.sh for one tinyconfig/x86_64 combo stamped
# 2026-01-05 10:00:00; sets RUN_DIR to the dir it wrote.
run_report() {
    local label="$1"
    tmpdir; local bdir="$_LAST_TMPDIR"
    make_build_dir "$bdir"
    BUILD_DIR="$bdir" DATA_REPO="$DATA_REPO" REPORT_DIR="$REPORT_DIR" \
    KERNEL_TREE="$KERNEL_TREE" CONFIGS=tinyconfig ARCHS=x86_64 \
    BUILD_ONLY_CONFIGS="allmodconfig randconfig" RUN_STAMP="2026-01-05T10:00:00Z" \
    LABEL="$label" GCC=gcc TOYBOX_VERSION=0.8.14 TIMEOUT=360 \
        "$REPO/lib/report.sh" > /dev/null 2>&1 || true
    RUN_DIR=$(find "$REPORT_DIR" -maxdepth 1 -mindepth 1 -type d -name "${label}-*2026-01-05_10-00-00-*")
}

# old_of FILE — the "Old:" dir named in a diff-prev / warnings-diff-prev file.
old_of() { grep -m1 '^Old:' "$1" | sed 's/^Old:[[:space:]]*//; s#.*/##'; }

# ── Scenario: stable-rc run diffs against the previous run of its series ─────

begin_test "stable-rc run: diff-prev against previous stable-rc run of the same series"
setup_kernel_tree 7.2 -rc1; setup_data_repo
seed_run stable-rc-7.2-2026-01-01_10-00-00-v7.2.5-rc1     # right one
seed_run stable-rc-7.1-2026-01-03_10-00-00-v7.1.9-rc1     # newer, other series
seed_run stable-7.2-2026-01-04_10-00-00-v7.2.5            # newer, other label
seed_run stable-rc-7.2-2026-01-06_10-00-00-v7.2.7-rc1     # same series, but later
run_report stable-rc
assert_ne "$RUN_DIR" "" "report dir written"
assert_file_exists "$RUN_DIR/diff-prev.txt" "diff-prev.txt written for a stable-rc run"
assert_eq "$(old_of "$RUN_DIR/diff-prev.txt")" "stable-rc-7.2-2026-01-01_10-00-00-v7.2.5-rc1" \
    "test diff: previous stable-rc 7.2 run"
assert_eq "$(old_of "$RUN_DIR/warnings-diff-prev.txt")" "stable-rc-7.2-2026-01-01_10-00-00-v7.2.5-rc1" \
    "warnings diff: same run as the test diff"

# ── Scenario: stable run is never diffed against a stable-rc run ─────────────

begin_test "stable run: never paired with a stable-rc run"
setup_kernel_tree 7.2 ""; setup_data_repo
seed_run stable-7.2-2026-01-01_10-00-00-v7.2.4
seed_run stable-rc-7.2-2026-01-04_10-00-00-v7.2.5-rc1
run_report stable
assert_eq "$(old_of "$RUN_DIR/diff-prev.txt")" "stable-7.2-2026-01-01_10-00-00-v7.2.4" \
    "previous stable run, not the newer stable-rc run"
assert_eq "$(old_of "$RUN_DIR/warnings-diff-prev.txt")" "stable-7.2-2026-01-01_10-00-00-v7.2.4" \
    "warnings diff: previous stable run"

# ── Scenario: next (preset) and linux-next (auto) runs pair with their own ────

begin_test "next run: diff-prev against previous next run, not mainline"
setup_kernel_tree 7.4 -rc3; setup_data_repo
seed_run next-7.4-2026-01-01_10-00-00-v7.4-rc3
seed_run mainline-7.4-2026-01-04_10-00-00-v7.4-rc3
run_report next
assert_eq "$(old_of "$RUN_DIR/diff-prev.txt")" "next-7.4-2026-01-01_10-00-00-v7.4-rc3" "previous next run"
assert_eq "$(old_of "$RUN_DIR/warnings-diff-prev.txt")" "next-7.4-2026-01-01_10-00-00-v7.4-rc3" \
    "warnings diff: previous next run"

begin_test "linux-next run: diff-prev against previous linux-next run"
setup_kernel_tree 7.4 -rc3; setup_data_repo
seed_run linux-next-7.4-2026-01-01_10-00-00-v7.4-rc3
seed_run mainline-7.4-2026-01-04_10-00-00-v7.4-rc3
run_report linux-next
assert_eq "$(old_of "$RUN_DIR/diff-prev.txt")" "linux-next-7.4-2026-01-01_10-00-00-v7.4-rc3" \
    "previous linux-next run"

# ── Scenario: first run of a new series falls back to the label's newest ─────

begin_test "new mainline series: falls back to the newest run of the label"
setup_kernel_tree 7.4 -rc1; setup_data_repo
seed_run mainline-7.3-2026-01-01_10-00-00-v7.3-rc6
seed_run mainline-7.3-2026-01-03_10-00-00-v7.3-rc7
run_report mainline
assert_eq "$(old_of "$RUN_DIR/diff-prev.txt")" "mainline-7.3-2026-01-03_10-00-00-v7.3-rc7" \
    "7.4-rc1 diffs against the last 7.3 run"

# ── Scenario: first run of a label gets no diff-prev ─────────────────────────

begin_test "first run of a label: no diff-prev, no cross-label fallback"
setup_kernel_tree 7.2 -rc1; setup_data_repo
seed_run stable-7.2-2026-01-01_10-00-00-v7.2.4
seed_run mainline-7.2-2026-01-02_10-00-00-v7.2-rc7
run_report stable-rc
assert_eq "$([[ -e $RUN_DIR/diff-prev.txt ]] && echo yes || echo no)" "no" "no diff-prev.txt"
assert_eq "$([[ -e $RUN_DIR/warnings-diff-prev.txt ]] && echo yes || echo no)" "no" \
    "no warnings-diff-prev.txt"
assert_contains "$(cat "$RUN_DIR/warnings-summary.txt")" "no previous stable-rc run" \
    "warnings summary says there is no previous run"

# ── Scenario: make diff (no args) pairs the newest run by time ───────────────

begin_test "diff.sh without args: newest run by time, not by name"
tmpdir; REPORT_DIR="$_LAST_TMPDIR"
seed_run mainline-7.4-2026-01-01_10-00-00-v7.4-rc1
seed_run mainline-7.4-2026-01-02_10-00-00-v7.4-rc2
seed_run linux-next-7.4-2026-01-03_10-00-00-v7.4-rc2
seed_run linux-next-7.4-2026-01-04_10-00-00-v7.4-rc3
out=$(REPORT_DIR="$REPORT_DIR" "$REPO/lib/diff.sh" 2>&1) || true
assert_contains "$out" "linux-next-7.4-2026-01-03_10-00-00-v7.4-rc2" "old = previous linux-next run"
assert_contains "$out" "linux-next-7.4-2026-01-04_10-00-00-v7.4-rc3" "new = newest run overall"
assert_not_contains "$out" "mainline-7.4" "mainline pair not chosen"

begin_test "diff.sh without args: clear error when the newest run has no predecessor"
tmpdir; REPORT_DIR="$_LAST_TMPDIR"
seed_run mainline-7.4-2026-01-01_10-00-00-v7.4-rc1
seed_run stable-rc-7.3-2026-01-02_10-00-00-v7.3.2-rc1
assert_exit1 "no-predecessor exits non-zero" env REPORT_DIR="$REPORT_DIR" "$REPO/lib/diff.sh"
out=$(REPORT_DIR="$REPORT_DIR" "$REPO/lib/diff.sh" 2>&1) || true
assert_contains "$out" "No earlier 'stable-rc' run" "error names the label"

finish
