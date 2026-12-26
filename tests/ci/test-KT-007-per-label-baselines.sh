#!/bin/bash
# KT-007 — per-label baselines.
#
# CAPs: cap.report.per-label-baseline
#
# All six clones share one reports dir. `make baseline` used to pin the last dir
# by *name* into one global reports/baseline link, so whichever clone ran it got
# a stable-rc run as its baseline, and every label diffed against it. Now each
# label has its own reports/baseline-<label> (and warnings-baseline-<label>),
# optionally narrowed to a series, and report.sh / warnings.sh only use the
# pin that belongs to the run's own label.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
FIXTURES="$REPO/tests/ci/fixtures"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
setup_git_stub
export TZ=UTC

VMSTATUS="$FIXTURES/reports/mainline-7.2-2026-01-01_10-00-00-v7.2-rc1/vmstatus-tinyconfig-x86_64.txt"

seed_run() {
    mkdir -p "$REPORT_DIR/$1"
    cp "$VMSTATUS" "$REPORT_DIR/$1/"
    : > "$REPORT_DIR/$1/warnings-tinyconfig-x86_64.txt"
}

# pin KIND [RUN] — lib/baseline.sh with a clean env; extra VAR=val via env.
pin() { env -u LABEL -u STABLE_RELEASE REPORT_DIR="$REPORT_DIR" KERNEL_TREE="${KERNEL_TREE:-/nonexistent}" \
        BUILD_DIR=/nonexistent "$@"; }

link_of() { [[ -L $REPORT_DIR/$1 ]] && readlink "$REPORT_DIR/$1" || echo "(none)"; }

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

# run_report LABEL — lib/report.sh for one combo stamped 2026-01-05 10:00:00.
# Sets RUN_DIR and REPORT_OUT (its output).
run_report() {
    local label="$1"
    tmpdir; local bdir="$_LAST_TMPDIR"
    make_build_dir "$bdir"
    REPORT_OUT=$(BUILD_DIR="$bdir" DATA_REPO="$DATA_REPO" REPORT_DIR="$REPORT_DIR" \
    KERNEL_TREE="$KERNEL_TREE" CONFIGS=tinyconfig ARCHS=x86_64 \
    BUILD_ONLY_CONFIGS="allmodconfig randconfig" RUN_STAMP="2026-01-05T10:00:00Z" \
    LABEL="$label" GCC=gcc TIMEOUT=360 \
        "$REPO/lib/report.sh" 2>&1) || true
    RUN_DIR=$(find "$REPORT_DIR" -maxdepth 1 -mindepth 1 -type d -name "${label}-*2026-01-05_10-00-00-*")
}

old_of() { grep -m1 '^Old:' "$1" | sed 's/^Old:[[:space:]]*//; s#.*/##'; }
exists() { [[ -e $1 ]] && echo yes || echo no; }

SRC_71=stable-rc-7.1-2026-01-01_10-00-00-v7.1.8-rc1
SRC_73=stable-rc-7.3-2026-01-02_10-00-00-v7.3.1-rc1
ML=mainline-7.4-2026-01-04_10-00-00-v7.4-rc1
ST=stable-7.3-2026-01-03_10-00-00-v7.3.1

# ── Scenario: make baseline pins the clone's own label, newest by time ───────

begin_test "baseline: pins the newest run of the clone's label as baseline-<label>"
setup_data_repo
seed_run "$SRC_71"; seed_run "$SRC_73"; seed_run "$ML"; seed_run "$ST"
out=$(pin LABEL=stable-rc "$REPO/lib/baseline.sh" baseline 2>&1) || true
assert_eq "$(link_of baseline-stable-rc)" "$SRC_73" "baseline-stable-rc → newest stable-rc run"
assert_eq "$(link_of baseline)" "(none)" "no global baseline link written"
assert_contains "$out" "Pinned: $SRC_73" "pin reported"
pin LABEL=mainline "$REPO/lib/baseline.sh" baseline > /dev/null 2>&1 || true
assert_eq "$(link_of baseline-mainline)" "$ML" "baseline-mainline → mainline run"
assert_eq "$(link_of baseline-stable-rc)" "$SRC_73" "other label's pin untouched"

begin_test "baseline: label auto-derived like report.sh when LABEL is unset"
setup_data_repo
seed_run "$ST"; seed_run "$ML"
pin STABLE_RELEASE=7.3 "$REPO/lib/baseline.sh" baseline > /dev/null 2>&1 || true
assert_eq "$(link_of baseline-stable)" "$ST" "STABLE_RELEASE → baseline-stable"

# ── Scenario: RUN= and BASELINE_SERIES=1 ─────────────────────────────────────

begin_test "baseline RUN=<dir>: pins that run under the label in its name"
setup_data_repo
seed_run "$SRC_71"; seed_run "$SRC_73"
pin LABEL=mainline "$REPO/lib/baseline.sh" baseline "reports/$SRC_71" > /dev/null 2>&1 || true
assert_eq "$(link_of baseline-stable-rc)" "$SRC_71" "label from the run name, not LABEL"
assert_eq "$(link_of baseline-mainline)" "(none)" "no mainline pin"

begin_test "baseline BASELINE_SERIES=1: pins baseline-<label>-<series>"
setup_data_repo
seed_run "$SRC_71"; seed_run "$SRC_73"
pin BASELINE_SERIES=1 "$REPO/lib/baseline.sh" warnings-baseline "$SRC_71" > /dev/null 2>&1 || true
assert_eq "$(link_of warnings-baseline-stable-rc-7.1)" "$SRC_71" "series-specific warnings pin"
assert_eq "$(link_of warnings-baseline-stable-rc)" "(none)" "label-wide pin untouched"

# ── Scenario: errors ─────────────────────────────────────────────────────────

begin_test "baseline: clear error when the label has no runs"
setup_data_repo
seed_run "$ML"
assert_exit1 "no stable-rc runs exits non-zero" pin LABEL=stable-rc "$REPO/lib/baseline.sh" baseline
out=$(pin LABEL=stable-rc "$REPO/lib/baseline.sh" baseline 2>&1) || true
assert_contains "$out" "no 'stable-rc' runs" "error names the label"
assert_exit1 "unknown kind rejected" pin "$REPO/lib/baseline.sh" nonsense
assert_exit1 "RUN outside REPORT_DIR rejected" pin "$REPO/lib/baseline.sh" baseline "$FIXTURES/reports"

# ── Scenario: report.sh diffs only against its own label's pin ───────────────

begin_test "report: stable-rc run uses baseline-stable-rc, never baseline-mainline"
setup_kernel_tree 7.3 -rc1; setup_data_repo
seed_run "$SRC_73"; seed_run "$ML"
ln -s "$SRC_73" "$REPORT_DIR/baseline-stable-rc"
ln -s "$ML" "$REPORT_DIR/baseline-mainline"
ln -s "$SRC_73" "$REPORT_DIR/warnings-baseline-stable-rc"
ln -s "$ML" "$REPORT_DIR/warnings-baseline-mainline"
run_report stable-rc
assert_eq "$(old_of "$RUN_DIR/diff-baseline.txt")" "$SRC_73" "diff-baseline.txt vs the stable-rc pin"
assert_eq "$(old_of "$RUN_DIR/warnings-diff-baseline.txt")" "$SRC_73" "warnings-diff-baseline.txt vs the stable-rc pin"

begin_test "report: series pin beats the label pin"
setup_kernel_tree 7.1 -rc1; setup_data_repo
seed_run "$SRC_71"; seed_run "$SRC_73"
ln -s "$SRC_73" "$REPORT_DIR/baseline-stable-rc"
ln -s "$SRC_71" "$REPORT_DIR/baseline-stable-rc-7.1"
run_report stable-rc
assert_eq "$(old_of "$RUN_DIR/diff-baseline.txt")" "$SRC_71" "7.1 run → baseline-stable-rc-7.1"

begin_test "report: label pin applies to every series of the label"
setup_kernel_tree 7.2 -rc1; setup_data_repo
seed_run "$SRC_71"; seed_run "$SRC_73"
ln -s "$SRC_73" "$REPORT_DIR/baseline-stable-rc"
ln -s "$SRC_71" "$REPORT_DIR/baseline-stable-rc-7.1"
run_report stable-rc
assert_eq "$(old_of "$RUN_DIR/diff-baseline.txt")" "$SRC_73" "7.2 run → label-wide pin"

begin_test "report: no pin for the label → no baseline diff"
setup_kernel_tree 7.4 -rc2; setup_data_repo
seed_run "$SRC_73"
ln -s "$SRC_73" "$REPORT_DIR/baseline-stable-rc"
ln -s "$SRC_73" "$REPORT_DIR/warnings-baseline-stable-rc"
run_report mainline
assert_eq "$(exists "$RUN_DIR/diff-baseline.txt")" "no" "no diff-baseline.txt"
assert_eq "$(exists "$RUN_DIR/warnings-diff-baseline.txt")" "no" "no warnings-diff-baseline.txt"

# ── Scenario: legacy global link ─────────────────────────────────────────────

begin_test "legacy reports/baseline: used for its own label only"
setup_kernel_tree 7.3 -rc1; setup_data_repo
seed_run "$SRC_73"
ln -s "$SRC_73" "$REPORT_DIR/baseline"
run_report mainline
assert_eq "$(exists "$RUN_DIR/diff-baseline.txt")" "no" "mainline run ignores a stable-rc legacy link"
rm -rf "$RUN_DIR"
run_report stable-rc
assert_eq "$(old_of "$RUN_DIR/diff-baseline.txt")" "$SRC_73" "stable-rc run still uses it"

begin_test "legacy link loses to the label pin; make baseline warns about it"
setup_kernel_tree 7.3 -rc1; setup_data_repo
seed_run stable-rc-7.3-2025-12-01_10-00-00-v7.3.0-rc1; seed_run "$SRC_73"
ln -s stable-rc-7.3-2025-12-01_10-00-00-v7.3.0-rc1 "$REPORT_DIR/baseline"
out=$(pin LABEL=stable-rc "$REPO/lib/baseline.sh" baseline 2>&1) || true
assert_contains "$out" "legacy global link" "warns about the legacy link"
run_report stable-rc
assert_eq "$(old_of "$RUN_DIR/diff-baseline.txt")" "$SRC_73" "label pin wins"

# ── Scenario: baseline links are never treated as runs ───────────────────────

begin_test "baseline links are not runs: diff.sh, warnings.sh, prev-run"
setup_data_repo
seed_run "$SRC_71"; seed_run "$SRC_73"
ln -s "$SRC_73" "$REPORT_DIR/baseline-stable-rc"
ln -s "$SRC_73" "$REPORT_DIR/baseline-stable-rc-7.3"
out=$(REPORT_DIR="$REPORT_DIR" "$REPO/lib/diff.sh" 2>&1) || true
assert_contains "$out" "$SRC_71" "bare diff pairs the two real runs"
assert_not_contains "$out" "baseline-stable" "no baseline link in the pairing"

# The listings use `find -type d`, which skips symlinks. Only mainline runs show
# a mistake there: a name without a stamp parses as an old mainline run, so a
# listed link would become the previous run of the first mainline run.
begin_test "legacy baseline links are not the previous mainline run"
setup_data_repo
seed_run "$SRC_73"
SRC_ML=mainline-7.3-2026-01-03_10-00-00-v7.3-rc1
seed_run "$SRC_ML"
ln -s "$SRC_73" "$REPORT_DIR/baseline"
ln -s "$SRC_73" "$REPORT_DIR/warnings-baseline"
out=$(REPORT_DIR="$REPORT_DIR" "$REPO/lib/diff.sh" 2>&1) || true
assert_contains "$out" "No earlier 'mainline' run" "bare diff.sh finds no previous run"
ml_dir="$REPORT_DIR/$SRC_ML"
rc=0; out=$(BUILD_DIR=/nonexistent CONFIGS=tinyconfig ARCHS=x86_64 REPORT_DIR="$REPORT_DIR" \
    "$REPO/lib/warnings.sh" "$ml_dir" 2>&1) || rc=$?
assert_eq "$rc" 0 "warnings.sh runs"
assert_eq "$(exists "$ml_dir/warnings-diff-prev.txt")" no "warnings.sh finds no previous run"
rm -rf "$ml_dir"
run_report mainline
assert_eq "$(exists "$RUN_DIR/summary.txt")" yes "report.sh runs"
assert_not_contains "$REPORT_OUT" "Diff vs previous run" "report.sh finds no previous run"
rm -rf "$RUN_DIR"
out=$(pin LABEL=mainline "$REPO/lib/baseline.sh" baseline 2>&1) || true
assert_contains "$out" "no 'mainline' runs" "baseline.sh does not pin a link"

# ── Scenario: make targets are wired ─────────────────────────────────────────

begin_test "make baseline / warnings-baseline call lib/baseline.sh"
setup_data_repo
seed_run "$SRC_71"; seed_run "$SRC_73"
make -s -C "$REPO" baseline REPORT_DIR="$REPORT_DIR" LABEL=stable-rc > /dev/null 2>&1 || true
assert_eq "$(link_of baseline-stable-rc)" "$SRC_73" "make baseline"
make -s -C "$REPO" warnings-baseline REPORT_DIR="$REPORT_DIR" RUN="$SRC_71" BASELINE_SERIES=1 > /dev/null 2>&1 || true
assert_eq "$(link_of warnings-baseline-stable-rc-7.1)" "$SRC_71" "make warnings-baseline RUN= BASELINE_SERIES=1"

finish
