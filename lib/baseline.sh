#!/bin/bash
# Pin a report run as the baseline for its label (KT-007).
#
# Usage: lib/baseline.sh KIND [RUN_DIR]
#   KIND     baseline | warnings-baseline
#   RUN_DIR  run to pin; default: newest run (by stamp) of this clone's label
#
# Env: REPORT_DIR (required); LABEL / STABLE_RELEASE / KERNEL_TREE / BUILD_DIR
#      to derive the clone's label exactly as report.sh does;
#      BASELINE_SERIES=1 pins <kind>-<label>-<series> instead of <kind>-<label>.
set -euo pipefail
. "$(dirname "$0")/common.sh"

require_env REPORT_DIR

KIND="${1:-}"
case "$KIND" in
    baseline|warnings-baseline) ;;
    *) die "Usage: lib/baseline.sh baseline|warnings-baseline [RUN_DIR]" ;;
esac
RUN="${2:-}"
TAG="[$KIND]"

[[ -d $REPORT_DIR ]] || die "$TAG REPORT_DIR not found: $REPORT_DIR — run make all first"

if [[ -n $RUN ]]; then
    RUN="${RUN%/}"
    [[ -d $RUN ]] || RUN="$REPORT_DIR/${RUN##*/}"
    [[ -d $RUN && ! -L $RUN ]] || die "$TAG RUN is not a report dir: ${2}"
    [[ $(cd "$(dirname "$RUN")" && pwd -P) == "$(cd "$REPORT_DIR" && pwd -P)" ]] \
        || die "$TAG RUN must be a dir directly inside $REPORT_DIR: $RUN"
    label=$(report_label_of "$RUN")
else
    kver=''
    [[ -n ${BUILD_DIR:-} && -f $BUILD_DIR/.kernel-version ]] && kver=$(cat "$BUILD_DIR/.kernel-version")
    if [[ ! $kver =~ ^v[0-9] && -n ${KERNEL_TREE:-} && -f $KERNEL_TREE/Makefile ]]; then
        kver=$(read_kernel_makefile_version 2>/dev/null || true)
    fi
    label=$(derive_report_label "$kver")
    mapfile -t runs < <(find "$REPORT_DIR" -maxdepth 1 -mindepth 1 -type d | sort)
    mine=()
    for d in "${runs[@]}"; do
        [[ $(report_label_of "$d") == "$label" ]] && mine+=("$d")
    done
    [[ ${#mine[@]} -gt 0 ]] || \
        die "$TAG no '$label' runs in $REPORT_DIR — run make all first, or pass RUN=<report dir>"
    RUN=$(report_newest_run "${mine[@]}")
fi

series=''
[[ ${BASELINE_SERIES:-0} == 1 ]] && series=$(report_series_of "$RUN")
[[ ${BASELINE_SERIES:-0} != 1 || -n $series ]] || die "$TAG BASELINE_SERIES=1 but $RUN has no series"
name=$(report_baseline_name "$KIND" "$label" "$series")

ln -sfn "${RUN##*/}" "$REPORT_DIR/$name"
info "$TAG Pinned: ${RUN##*/} → $REPORT_DIR/$name"
if [[ -L $REPORT_DIR/$KIND ]]; then
    legacy=$(readlink "$REPORT_DIR/$KIND")
    warn "$TAG legacy global link $REPORT_DIR/$KIND → $legacy is used only for '$(report_label_of "$legacy")' runs without their own pin; remove it once every label is pinned"
fi
