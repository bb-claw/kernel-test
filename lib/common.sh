#!/bin/bash
# Sourced by all lib scripts — not invoked directly.

# Colour support: only when stdout is a terminal
if [[ -t 1 ]] && command -v tput &>/dev/null; then
    _GRN=$(tput setaf 2); _RED=$(tput setaf 1); _YLW=$(tput setaf 3); _RST=$(tput sgr0)
else
    _GRN=''; _RED=''; _YLW=''; _RST=''
fi

# Epoch captured once per process at source time; used for [+Ns] elapsed prefix.
_LOG_START=${_LOG_START:-$(date -u +%s)}

# When CONFIG and ARCH are set (build.sh, vm.sh) each line is prefixed with
# elapsed seconds and the combo identity so parallel output stays readable.
log() {
    local _ts _el
    _ts=$(date -u +%H:%M:%S)
    _el=$(( $(date -u +%s) - _LOG_START ))
    printf '%s [%4d] %-16s %-6s %s\n' "$_ts" "$_el" "${CONFIG:--}" "${ARCH:--}" "$*"
}
info() { log "${_GRN}INFO${_RST}  $*"; }
warn() { log "${_YLW}WARN${_RST}  $*" >&2; }
die()  { log "${_RED}ERROR${_RST} $*" >&2; exit 1; }

# Usage: require_env VAR [VAR ...]
# Abort if any listed variable is unset or empty.
require_env() {
    local var
    for var in "$@"; do
        [[ -v $var && -n ${!var} ]] || die "Required variable \$$var is not set"
    done
}

# Parse VERSION/PATCHLEVEL/SUBLEVEL/EXTRAVERSION from KERNEL_TREE/Makefile.
# Sets KMV_TAG (e.g. v7.2-rc2) and KMV_FULL (e.g. 7.2.0-rc2).
# Echos KMV_TAG; returns 1 if the file is not readable.
read_kernel_makefile_version() {
    local mf="${KERNEL_TREE}/Makefile"
    [[ -f $mf ]] || return 1
    local _ver _pl _sl _ev
    _ver=$(grep -m1 '^VERSION[[:space:]]*='      "$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]')
    _pl=$( grep -m1 '^PATCHLEVEL[[:space:]]*='   "$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]')
    _sl=$( grep -m1 '^SUBLEVEL[[:space:]]*='     "$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]')
    _ev=$( grep -m1 '^EXTRAVERSION[[:space:]]*=' "$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]')
    # shellcheck disable=SC2034  # read by caller (checkout.sh) after sourcing common.sh
    KMV_FULL="${_ver}.${_pl}.${_sl}${_ev}"
    if [[ ${_sl:-0} -eq 0 && $_ev == -rc* ]]; then
        KMV_TAG="v${_ver}.${_pl}${_ev}"
    elif [[ ${_sl:-0} -gt 0 ]]; then
        KMV_TAG="v${_ver}.${_pl}.${_sl}${_ev}"
    else
        KMV_TAG="v${_ver}.${_pl}${_ev}"
    fi
    echo "$KMV_TAG"
}

# Shared fetch helpers — used by lib/fetch*.sh scripts.

# Set GIT array for git operations on KERNEL_TREE with timeout config.
setup_git_array() {
    GIT=( git -C "$KERNEL_TREE" -c http.lowSpeedLimit=0 -c http.lowSpeedTime=0 )
}

# git reset --hard FETCH_HEAD; die on failure. Requires setup_git_array first.
reset_to_fetch_head() {
    info "Resetting HEAD to FETCH_HEAD ..."
    "${GIT[@]}" reset --hard FETCH_HEAD \
        || die "Failed to reset to FETCH_HEAD"
}

# Read version from kernel Makefile; write to build/.kernel-version.
# Sets KERNEL_VERSION in the caller's scope.
write_kernel_version() {
    KERNEL_VERSION=$(read_kernel_makefile_version) \
        || die "Could not read version from $KERNEL_TREE/Makefile"
    mkdir -p "$BUILD_DIR"
    printf '%s\n' "$KERNEL_VERSION" > "$BUILD_DIR/.kernel-version"
}

# arch_cross_compile <arch>
# Prints the CROSS_COMPILE prefix for cross-compile arches, or "" for native (x86_64, i386).
arch_cross_compile() {
    case "$1" in
        arm64) printf '%s' "aarch64-linux-gnu-" ;;
        riscv) printf '%s' "riscv64-linux-gnu-" ;;
        *)     printf '%s' "" ;;
    esac
}

# arch_kernel_image <arch>
# Prints the kernel image filename for an arch (bzImage for x86; Image for arm64/riscv).
arch_kernel_image() {
    case "$1" in
        arm64|riscv) printf '%s' "Image"   ;;
        *)           printf '%s' "bzImage" ;;
    esac
}

# arch_toybox_name <arch>
# Prints the Toybox binary suffix for an arch (matches landley.net download names).
arch_toybox_name() {
    case "$1" in
        x86_64) printf '%s' "x86_64"  ;;
        i386)   printf '%s' "i686"    ;;
        arm64)  printf '%s' "aarch64" ;;
        riscv)  printf '%s' "riscv64" ;;
        *)      die "Unsupported arch for Toybox: $1 (no binary mapping)" ;;
    esac
}

# apply_arch_overlay <dot_config> <configs_dir> <profile> <arch>
# Silently appends <configs_dir>/<profile>-<arch>.config to <dot_config> if the file exists.
apply_arch_overlay() {
    local dot_config="$1" configs_dir="$2" profile="$3" arch="$4"
    local overlay="${configs_dir}/${profile}-${arch}.config"
    [[ -f "$overlay" ]] && cat "$overlay" >> "$dot_config" || true
}

# Usage: is_build_only <config>
# Returns 0 if config is in BUILD_ONLY_CONFIGS, 1 otherwise.
is_build_only() {
    local cfg="$1" bc
    for bc in ${BUILD_ONLY_CONFIGS:-}; do
        [[ $cfg == "$bc" ]] && return 0
    done
    return 1
}

# ── Serial output parsing ─────────────────────────────────────────────────────
# Shared by lib/vm.sh (QEMU) and lib/board.sh (hardware). All functions read
# from a dmesg file and communicate via globals so callers can inspect results.

# parse_serial_output <dmesg_file>
# Parse a captured serial transcript. Sets result globals; safe to call on an
# empty or missing file (all counters stay 0).
# Sets: BOOT_OK PANIC OOPS TEST_DONE
#       PASS_COUNT FAIL_COUNT TESTS_TOTAL FAILED_TESTS
#       KUNIT_PASS KUNIT_FAIL CANARY_EARLY
parse_serial_output() {
    local dmesg_file="$1"
    BOOT_OK=0; PANIC=0; OOPS=0; TEST_DONE=0
    PASS_COUNT=0; FAIL_COUNT=0; TESTS_TOTAL=0; FAILED_TESTS=''
    KUNIT_PASS=0; KUNIT_FAIL=0; CANARY_EARLY=''

    [[ -s $dmesg_file ]] || return 0

    grep -q  'BOOT_OK:'     "$dmesg_file" 2>/dev/null && BOOT_OK=1   || true
    grep -qi 'Kernel panic' "$dmesg_file" 2>/dev/null && PANIC=1     || true
    grep -q  'Oops:'        "$dmesg_file" 2>/dev/null && OOPS=1      || true
    grep -qF 'TEST_DONE'    "$dmesg_file" 2>/dev/null && TEST_DONE=1 || true

    PASS_COUNT=$(grep -c '^< TEST PASS:' "$dmesg_file" 2>/dev/null || true)
    FAIL_COUNT=$(grep -c '^< TEST FAIL:' "$dmesg_file" 2>/dev/null || true)
    PASS_COUNT=${PASS_COUNT:-0}
    FAIL_COUNT=${FAIL_COUNT:-0}
    TESTS_TOTAL=$(( PASS_COUNT + FAIL_COUNT ))
    FAILED_TESTS=$(grep '^< TEST FAIL:' "$dmesg_file" 2>/dev/null \
        | sed 's/\r//; s/^< TEST FAIL: //' | tr '\n' ' ' | sed 's/ $//' || true)
    FAILED_TESTS=${FAILED_TESTS:-}

    # CANARY marker: always scan; distinguish reached/missing/absent.
    # "missing" is only meaningful when CANARY=1 (build was canary-patched).
    if grep -q '\[BOOT_CANARY\]' "$dmesg_file" 2>/dev/null; then
        CANARY_EARLY=reached
    elif [[ "${CANARY:-0}" == 1 ]]; then
        CANARY_EARLY=missing
    fi

    if grep -qE 'KTAP version|# Subtest:' "$dmesg_file" 2>/dev/null; then
        # Optional timestamp prefix `[  N.NNNNNN] ` — present in QEMU/board dmesg when
        # CONFIG_PRINTK_TIME=y; absent when =n (bare board output with printk time disabled).
        KUNIT_PASS=$(sed 's/\x1b\[[0-9;]*m//g; s/\r//' "$dmesg_file" \
            | grep -cE '^(\[[ 0-9.]+\] )?ok [0-9]+'     || true)
        KUNIT_FAIL=$(sed 's/\x1b\[[0-9;]*m//g; s/\r//' "$dmesg_file" \
            | grep -cE '^(\[[ 0-9.]+\] )?not ok [0-9]+' || true)
        KUNIT_PASS=${KUNIT_PASS:-0}
        KUNIT_FAIL=${KUNIT_FAIL:-0}
    fi
}

# determine_boot_status <dmesg_file> <exit_code> <timeout_occurred>
# Reads globals from parse_serial_output; sets BOOT_STATUS and FAIL_REASON.
# exit_code=124 (QEMU timeout command) or timeout_occurred=1 (board read -t)
# both map to a timeout failure — callers use whichever applies to their boot
# mechanism.
determine_boot_status() {
    local dmesg_file="$1" exit_code="$2" timeout_occurred="$3"
    BOOT_STATUS=FAIL
    FAIL_REASON=''

    if [[ $BOOT_OK -eq 1 && $PANIC -eq 0 && $OOPS -eq 0 ]]; then
        if [[ $TEST_DONE -eq 0 ]]; then
            FAIL_REASON="Init started but TEST_DONE not reached — kernel may have crashed mid-test"
        else
            BOOT_STATUS=PASS
        fi
    elif [[ $PANIC -eq 1 ]]; then
        FAIL_REASON=$(grep -m1 'Kernel panic' "$dmesg_file" 2>/dev/null || echo 'Kernel panic')
    elif [[ $OOPS -eq 1 ]]; then
        FAIL_REASON=$(grep -m1 'Oops:' "$dmesg_file" 2>/dev/null || echo 'Oops')
    elif [[ $exit_code -eq 124 || $timeout_occurred -eq 1 ]]; then
        FAIL_REASON="Timeout — kernel did not reach init"
    elif [[ $exit_code -eq 0 && ! -s $dmesg_file ]]; then
        FAIL_REASON="No console output (exit 0)"
    else
        FAIL_REASON="Did not reach init (exit ${exit_code})"
    fi
}

# write_run_status <status_file> <start_time> <duration>
# Write vm.status KEY=VALUE lines from result globals.
# Caller records start time and computes duration before calling.
write_run_status() {
    local status_file="$1" start_time="$2" duration="$3"
    {
        printf 'BOOT=%s\n'        "$BOOT_STATUS"
        printf 'TEST_DONE=%d\n'   "$TEST_DONE"
        printf 'TESTS_TOTAL=%d\n' "$TESTS_TOTAL"
        printf 'TESTS_PASS=%d\n'  "$PASS_COUNT"
        printf 'TESTS_FAIL=%d\n'  "$FAIL_COUNT"
        printf 'KUNIT_PASS=%d\n'  "$KUNIT_PASS"
        printf 'KUNIT_FAIL=%d\n'  "$KUNIT_FAIL"
        printf 'START_TIME=%s\n'  "$start_time"
        printf 'DURATION=%d\n'    "$duration"
        if [[ -n ${FAIL_REASON:-}  ]]; then printf 'FAIL_REASON=%s\n'  "$FAIL_REASON";  fi
        if [[ -n ${FAILED_TESTS:-} ]]; then printf 'FAILED_TESTS=%s\n' "$FAILED_TESTS"; fi
        if [[ -n ${CANARY_EARLY:-} ]]; then printf 'CANARY_EARLY=%s\n' "$CANARY_EARLY"; fi
    } > "$status_file"
}

# log_run_result <run_label>
# Log the run summary. Returns 0 on full PASS; 1 on PARTIAL or FAIL.
# Callers do: log_run_result "$label" || exit 1
log_run_result() {
    local run_label="$1" kunit_total total_fail _ft
    kunit_total=$(( KUNIT_PASS + KUNIT_FAIL ))
    total_fail=$(( FAIL_COUNT + KUNIT_FAIL ))

    if [[ $BOOT_STATUS == PASS ]]; then
        if [[ $total_fail -eq 0 ]]; then
            if [[ $kunit_total -gt 0 ]]; then
                info "PASS  $run_label — boot OK, tests ${PASS_COUNT}/${TESTS_TOTAL}, kunit ${KUNIT_PASS}/${kunit_total}"
            else
                info "PASS  $run_label — boot OK, tests ${PASS_COUNT}/${TESTS_TOTAL}"
            fi
            return 0
        else
            if [[ $FAIL_COUNT -gt 0 && $KUNIT_FAIL -gt 0 ]]; then
                warn "PARTIAL  $run_label — booted, but ${FAIL_COUNT} test(s) and ${KUNIT_FAIL} kunit test(s) failed"
            elif [[ $FAIL_COUNT -gt 0 ]]; then
                warn "PARTIAL  $run_label — booted, but ${FAIL_COUNT} test(s) failed"
            else
                warn "PARTIAL  $run_label — booted, but ${KUNIT_FAIL} kunit test(s) failed"
            fi
            for _ft in $FAILED_TESTS; do warn "  FAIL: $_ft"; done
            return 1
        fi
    else
        warn "FAIL  $run_label — ${FAIL_REASON}"
        return 1
    fi
}

# ── Config cache helpers ──────────────────────────────────────────────────────

# config_cache_hash <commit> [fragment_file ...]
# Returns a single sha256 over the kernel commit + sha256 of each existing fragment.
# Missing fragment files are silently skipped (arch overlays are optional).
config_cache_hash() {
    local commit="$1"; shift
    local combined="$commit"
    local f
    for f in "$@"; do
        [[ -f "$f" ]] && combined+=$(sha256sum "$f" | cut -d' ' -f1)
    done
    printf '%s' "$combined" | sha256sum | cut -d' ' -f1
}

# config_cache_valid <hash_file> <commit> [fragment_file ...]
# Returns 0 if <hash_file> exists and its content matches config_cache_hash output.
config_cache_valid() {
    local hash_file="$1"; shift
    [[ -f "$hash_file" ]] || return 1
    local stored; stored=$(cat "$hash_file")
    local current; current=$(config_cache_hash "$@")
    [[ "$stored" == "$current" ]]
}

# detect_lld — returns 0 if ld.lld is present and meets the kernel minimum version.
# Reads: USE_LLD (default 1), KERNEL_TREE (for scripts/min-tool-version.sh).
# Sets: LLD_VERSION (actual version string), LLD_MIN (effective minimum).
detect_lld() {
    LLD_VERSION="" LLD_MIN="17.0.1"
    [[ "${USE_LLD:-1}" == "0" ]] && return 1
    command -v ld.lld >/dev/null 2>&1 || return 1
    LLD_VERSION=$(ld.lld --version 2>/dev/null | grep -o '[0-9]\+\.[0-9]\+\.[0-9]\+' | head -1)
    [[ -z "$LLD_VERSION" ]] && return 1
    if [[ -x "${KERNEL_TREE:-}/scripts/min-tool-version.sh" ]]; then
        local _raw
        _raw=$(bash "${KERNEL_TREE}/scripts/min-tool-version.sh" lld 2>/dev/null || true)
        [[ -n "$_raw" ]] && LLD_MIN="$_raw"
    fi
    [[ "$(printf '%s\n' "$LLD_MIN" "$LLD_VERSION" | sort -V | head -1)" == "$LLD_MIN" ]]
}

# ── Report dir names ─────────────────────────────────────────────────────────
# report.sh names each run <label>-<series>-<YYYY-MM-DD_HH-MM-SS>-<kver>, e.g.
#   stable-rc-7.1-2026-08-07_15-16-37-v7.1.8-rc1
# <label> is LABEL verbatim: presets write mainline / stable-rc / next, auto
# detection writes stable / linux-next / mainline, and LABEL= may be anything.
# It may contain '-', so it is everything before -<series>-<stamp>-, never
# ${name%%-*} (that turned stable-rc into stable and next into mainline).
REPORT_STAMP_RE='[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}'
REPORT_NAME_RE="^(.+)-([^-]+)-(${REPORT_STAMP_RE})-(.+)\$"

# _report_parse DIR — set RP_LABEL, RP_SERIES, RP_STAMP for one report dir
# without a subshell (report dirs number in the thousands). Old pre-label dirs
# (YYYY-MM-DD_HH-MM-SS_<ver>) count as mainline with no series.
_report_parse() {
    local b="${1%/}"
    b="${b##*/}"
    RP_LABEL=mainline RP_SERIES='' RP_STAMP=''
    if [[ $b =~ $REPORT_NAME_RE ]]; then
        RP_LABEL=${BASH_REMATCH[1]} RP_SERIES=${BASH_REMATCH[2]} RP_STAMP=${BASH_REMATCH[3]}
    elif [[ $b =~ ($REPORT_STAMP_RE) ]]; then
        RP_STAMP=${BASH_REMATCH[1]}
    fi
}

report_label_of()  { _report_parse "$1"; printf '%s\n' "$RP_LABEL"; }
report_series_of() { _report_parse "$1"; printf '%s\n' "$RP_SERIES"; }
report_stamp_of()  { _report_parse "$1"; printf '%s\n' "$RP_STAMP"; }

# report_newest_run DIR... — print the run with the latest stamp (not the last
# by name: "stable-rc-…" sorts after every "mainline-…" whatever its date).
report_newest_run() {
    local d best='' best_stamp=''
    for d in "$@"; do
        _report_parse "$d"
        if [[ -z $best || ! $RP_STAMP < $best_stamp ]]; then
            best=$d best_stamp=$RP_STAMP
        fi
    done
    [[ -z $best ]] || printf '%s\n' "$best"
}

# report_prev_run RUN DIR... — print the run RUN should be compared with:
# same label, stamped strictly before RUN; the newest one of RUN's series
# (major.minor) if there is one, else the newest one of the label. Prints
# nothing when there is none.
# Series first because the stable-rc-7.1 / -7.2 / rolling clones share the
# label "stable-rc" and interleave in one reports dir: a 7.1.y run must not be
# diffed against a 7.3.y run. A new mainline series (7.4-rc1) still finds the
# last 7.3 run through the label fallback.
report_prev_run() {
    local run="${1%/}" d label series stamp
    local same='' same_stamp='' any='' any_stamp=''
    shift
    _report_parse "$run"
    label=$RP_LABEL series=$RP_SERIES stamp=$RP_STAMP
    for d in "$@"; do
        d="${d%/}"
        [[ ${d##*/} == "${run##*/}" ]] && continue
        _report_parse "$d"
        [[ $RP_LABEL == "$label" ]] || continue
        [[ -z $stamp || $RP_STAMP < $stamp ]] || continue
        if [[ -z $any || ! $RP_STAMP < $any_stamp ]]; then
            any=$d any_stamp=$RP_STAMP
        fi
        if [[ $RP_SERIES == "$series" ]] && [[ -z $same || ! $RP_STAMP < $same_stamp ]]; then
            same=$d same_stamp=$RP_STAMP
        fi
    done
    d=${same:-$any}
    [[ -z $d ]] || printf '%s\n' "$d"
}

# derive_report_label KVER — the label report.sh files a run under: LABEL when
# set (presets set it), else STABLE_RELEASE → stable, a linux-next tree →
# linux-next, a vX.Y.Z version → stable, otherwise mainline.
derive_report_label() {
    local kver="${1:-}"
    if [[ -n ${LABEL:-} ]]; then
        printf '%s\n' "$LABEL"
    elif [[ -n ${STABLE_RELEASE:-} ]]; then
        echo stable
    elif [[ ${KERNEL_TREE:-} == *linux-next* ]]; then
        echo linux-next
    elif [[ $kver =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo stable
    else
        echo mainline
    fi
}

# ── Pinned baselines ─────────────────────────────────────────────────────────
# A baseline is a symlink in REPORT_DIR to one run dir. KIND is "baseline"
# (test results, diff-baseline.txt) or "warnings-baseline"
# (warnings-diff-baseline.txt). Every clone writes into one shared reports dir,
# so baselines are per label (KT-007):
#   <kind>-<label>-<series>   pinned with BASELINE_SERIES=1 (stable-rc-7.1 vs -7.2)
#   <kind>-<label>            the default pin
#   <kind>                    legacy global link; honoured only when it points
#                             at a run of the same label
# Symlinks are invisible to the `find -type d` run listings.

# report_baseline_name KIND LABEL [SERIES] — the link name to pin.
report_baseline_name() {
    local kind="$1" label="$2" series="${3:-}"
    if [[ -n $series ]]; then
        printf '%s-%s-%s\n' "$kind" "$label" "$series"
    else
        printf '%s-%s\n' "$kind" "$label"
    fi
}

# report_baseline_for REPORT_DIR KIND RUN — print the baseline dir RUN should be
# diffed against (most specific link first), or nothing. A baseline that is RUN
# itself does not count.
report_baseline_for() {
    local rdir="${1%/}" kind="$2" run="${3%/}" label series link target self
    _report_parse "$run"
    label=$RP_LABEL series=$RP_SERIES
    self=$(readlink -f "$run" 2>/dev/null || printf '%s' "$run")
    for link in ${series:+"$rdir/$(report_baseline_name "$kind" "$label" "$series")"} \
                "$rdir/$(report_baseline_name "$kind" "$label")" "$rdir/$kind"; do
        [[ -L $link ]] || continue
        target=$(readlink -f "$link" 2>/dev/null) || continue
        [[ -d $target && $target != "$self" ]] || continue
        if [[ $link == "$rdir/$kind" ]]; then
            _report_parse "$target"
            [[ $RP_LABEL == "$label" ]] || continue
        fi
        printf '%s\n' "$target"
        return 0
    done
    return 0
}
