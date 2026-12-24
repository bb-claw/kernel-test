#!/bin/bash
# Tests for lib/common.sh pure helper functions.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
# shellcheck source=lib/common.sh
. "$REPO/lib/common.sh"

# ── arch_cross_compile ────────────────────────────────────────────────────────

begin_test "arch_cross_compile"
assert_eq "$(arch_cross_compile arm64)"  "aarch64-linux-gnu-"  "arm64 prefix"
assert_eq "$(arch_cross_compile riscv)"  "riscv64-linux-gnu-"  "riscv prefix"
assert_eq "$(arch_cross_compile x86_64)" ""                    "x86_64 native"
assert_eq "$(arch_cross_compile i386)"   ""                    "i386 native"

# ── arch_kernel_image ─────────────────────────────────────────────────────────

begin_test "arch_kernel_image"
assert_eq "$(arch_kernel_image x86_64)" "bzImage" "x86_64 image"
assert_eq "$(arch_kernel_image i386)"   "bzImage" "i386 image"
assert_eq "$(arch_kernel_image arm64)"  "Image"   "arm64 image"
assert_eq "$(arch_kernel_image riscv)"  "Image"   "riscv image"

# ── arch_toybox_name ──────────────────────────────────────────────────────────

begin_test "arch_toybox_name"
assert_eq "$(arch_toybox_name x86_64)" "x86_64"  "x86_64 toybox"
assert_eq "$(arch_toybox_name i386)"   "i686"    "i386 toybox"
assert_eq "$(arch_toybox_name arm64)"  "aarch64" "arm64 toybox"
assert_eq "$(arch_toybox_name riscv)"  "riscv64" "riscv toybox"

# ── apply_arch_overlay ────────────────────────────────────────────────────────

begin_test "apply_arch_overlay"
tmpdir; cfgdir="$_LAST_TMPDIR"
dot_config="$cfgdir/.config"
printf 'CONFIG_BASE=y\n' > "$dot_config"
# overlay present — should be appended
printf 'CONFIG_OVERLAY=y\n' > "$cfgdir/tinyconfig-x86_64.config"
apply_arch_overlay "$dot_config" "$cfgdir" "tinyconfig" "x86_64"
assert_contains "$(cat "$dot_config")" "CONFIG_OVERLAY=y" "overlay appended"
# overlay absent — should be a no-op (no error)
assert_exit0 "no-overlay-no-error" apply_arch_overlay "$dot_config" "$cfgdir" "tinyconfig" "arm64"

# ── read_kernel_makefile_version ──────────────────────────────────────────────

begin_test "read_kernel_makefile_version"
setup_kernel_tree "7.2" "-rc5"
ver=$(KERNEL_TREE="$KERNEL_TREE" read_kernel_makefile_version)
assert_eq "$ver" "v7.2-rc5" "rc tag format"

setup_kernel_tree "7.1" ".3"
ver2=$(KERNEL_TREE="$KERNEL_TREE" read_kernel_makefile_version)
assert_eq "$ver2" "v7.1.3" "stable tag format"

# ── report dir names ──────────────────────────────────────────────────────────

begin_test "report_label_of: label is LABEL verbatim, dashes included"
assert_eq "$(report_label_of mainline-7.2-2026-01-01_10-00-00-v7.2-rc1)"        "mainline"   "mainline"
assert_eq "$(report_label_of stable-7.1-2026-01-01_10-00-00-v7.1.3)"            "stable"     "stable"
assert_eq "$(report_label_of longterm-6.12-2026-01-01_10-00-00-v6.12.9)"        "longterm"   "longterm"
assert_eq "$(report_label_of stable-rc-7.1-2026-08-07_15-16-37-v7.1.8-rc1)"     "stable-rc"  "stable-rc (preset) is not stable"
assert_eq "$(report_label_of next-7.4-2026-11-01_10-00-00-v7.4-rc3)"            "next"       "next (preset) is not mainline"
assert_eq "$(report_label_of linux-next-7.3-2026-01-01_10-00-00-next-20260101)" "linux-next" "linux-next keeps its dash"
assert_eq "$(report_label_of dev-7.4-2026-11-21_21-14-11-v7.4-rc3)"             "dev"        "custom LABEL="
assert_eq "$(report_label_of mainline-unknown-2026-01-01_10-00-00-unknown)"     "mainline"   "unparseable kernel version"
assert_eq "$(report_label_of /r/stable-rc-7.3-2026-12-21_23-02-15-v7.3.11-rc1/)" "stable-rc" "path prefix + trailing slash"
assert_eq "$(report_label_of 2025-12-01_10-00-00_v7.1)"                         "mainline"   "pre-label dir"

begin_test "report_series_of / report_stamp_of"
assert_eq "$(report_series_of stable-rc-7.1-2026-08-07_15-16-37-v7.1.8-rc1)" "7.1"                 "series"
assert_eq "$(report_stamp_of  stable-rc-7.1-2026-08-07_15-16-37-v7.1.8-rc1)" "2026-08-07_15-16-37" "stamp"
assert_eq "$(report_series_of 2025-12-01_10-00-00_v7.1)"                     ""                    "pre-label: no series"
assert_eq "$(report_stamp_of  2025-12-01_10-00-00_v7.1)"                     "2025-12-01_10-00-00" "pre-label: stamp"

begin_test "report_newest_run: by stamp, not by name"
assert_eq "$(report_newest_run stable-rc-7.1-2026-01-01_10-00-00-v7.1.8-rc1 mainline-7.4-2026-01-02_10-00-00-v7.4-rc1)" \
    "mainline-7.4-2026-01-02_10-00-00-v7.4-rc1" "newer mainline beats name-later stable-rc"
assert_eq "$(report_newest_run)" "" "no runs: empty"

begin_test "report_prev_run: same label, earlier, same series first"
runs=(
    stable-rc-7.1-2026-01-01_10-00-00-v7.1.8-rc1
    stable-rc-7.3-2026-01-02_10-00-00-v7.3.1-rc1
    stable-7.1-2026-01-03_10-00-00-v7.1.8
    stable-rc-7.1-2026-01-04_10-00-00-v7.1.9-rc1
    stable-rc-7.1-2026-01-09_10-00-00-v7.1.10-rc1
    mainline-7.3-2026-01-01_10-00-00-v7.3-rc7
    mainline-7.4-2026-01-05_10-00-00-v7.4-rc1
    2025-12-01_10-00-00_v7.2
)
assert_eq "$(report_prev_run stable-rc-7.1-2026-01-05_10-00-00-v7.1.9-rc2 "${runs[@]}")" \
    "stable-rc-7.1-2026-01-04_10-00-00-v7.1.9-rc1" "newest earlier same-series run; later and other-series skipped"
assert_eq "$(report_prev_run stable-rc-7.2-2026-01-05_10-00-00-v7.2.1-rc1 "${runs[@]}")" \
    "stable-rc-7.1-2026-01-04_10-00-00-v7.1.9-rc1" "no same-series run: newest earlier run of the label"
assert_eq "$(report_prev_run stable-7.1-2026-01-05_10-00-00-v7.1.9 "${runs[@]}")" \
    "stable-7.1-2026-01-03_10-00-00-v7.1.8" "stable never pairs with stable-rc"
assert_eq "$(report_prev_run mainline-7.4-2026-01-06_10-00-00-v7.4-rc2 "${runs[@]}")" \
    "mainline-7.4-2026-01-05_10-00-00-v7.4-rc1" "mainline same series"
assert_eq "$(report_prev_run mainline-7.3-2026-01-01_10-00-00-v7.3-rc7 "${runs[@]}")" \
    "2025-12-01_10-00-00_v7.2" "itself skipped; pre-label dir still counts as earlier mainline"
assert_eq "$(report_prev_run next-7.4-2026-01-06_10-00-00-v7.4-rc2 "${runs[@]}")" \
    "" "first run of a label: nothing"

begin_test "derive_report_label: same rules report.sh always used"
assert_eq "$(LABEL=stable-rc derive_report_label v7.3.1-rc1)"                       "stable-rc"  "LABEL wins"
assert_eq "$(LABEL='' STABLE_RELEASE=7.3 derive_report_label v7.3.1)"               "stable"     "STABLE_RELEASE"
assert_eq "$(LABEL='' STABLE_RELEASE='' KERNEL_TREE=/x/linux-next derive_report_label v7.4-rc1)" "linux-next" "linux-next tree"
assert_eq "$(LABEL='' STABLE_RELEASE='' KERNEL_TREE=/x/linux derive_report_label v7.3.2)"        "stable"     "vX.Y.Z"
assert_eq "$(LABEL='' STABLE_RELEASE='' KERNEL_TREE=/x/linux derive_report_label v7.4-rc1)"      "mainline"   "rc → mainline"

begin_test "report_baseline_name"
assert_eq "$(report_baseline_name baseline stable-rc)"              "baseline-stable-rc"              "label pin"
assert_eq "$(report_baseline_name warnings-baseline stable-rc 7.1)" "warnings-baseline-stable-rc-7.1" "series pin"

finish
