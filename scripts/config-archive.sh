#!/bin/bash
# Scan all report directories and populate two config archives:
#   configs/archive_passed/  — configs that produced at least one PASS result
#   configs/archive_failed/  — configs that only ever produced FAIL results
#
# Deduplication key: SHA256 fingerprint. "Passed wins": a config that failed in
# one run but later passed appears only in archive_passed/.
# Processes reports in reverse chronological order so the most recent version
# is used in the archive filename.
#
# Designed for cross-clone use: run in kernel-test, kernel-test-stable, and
# kernel-test-stable-rc — each adds its own entries without deleting entries
# contributed by other clones.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DATA_REPO="${DATA_REPO:-}"
[[ -n $DATA_REPO && -d $DATA_REPO ]] || \
    { printf '[config-archive] ERROR: DATA_REPO directory does not exist: %s\nRun: make bootstrap\n' "${DATA_REPO:-<unset>}" >&2; exit 1; }
REPORT_ROOT="$DATA_REPO/reports"
PASSED_DIR="$DATA_REPO/configs/archive_passed"
FAILED_DIR="$DATA_REPO/configs/archive_failed"

info() { printf '[config-archive] %s\n' "$*"; }
warn() { printf '[config-archive] WARN: %s\n' "$*" >&2; }

git -C "$DATA_REPO" pull --rebase --autostash
mkdir -p "$PASSED_DIR" "$FAILED_DIR"

# Associative arrays keyed by sha256.
# Separate arrays avoid IFS/colon separator ambiguity with paths.
declare -A PASS_CONFIG PASS_ARCH PASS_VERSION PASS_PATH
declare -A FAIL_CONFIG FAIL_ARCH FAIL_VERSION FAIL_PATH FAIL_REASON

total_reports=0
total_entries=0
total_pass=0
total_fail=0

# Return field 3 (Build) from the config table row for (config, arch).
# Config table rows: no leading whitespace; field 4 is PASS/FAIL/TIMEOUT/build-only/?.
# Fingerprint table rows: leading whitespace; field 4 is OK or MISMATCH.
# We exclude fingerprint rows by requiring no leading whitespace.
get_build_status() {
    local summary="$1" config="$2" arch="$3"
    awk -v c="$config" -v a="$arch" \
        '$0 !~ /^[[:space:]]/ && $1==c && $2==a { print $3; exit }' \
        "$summary"
}

# Map any reason text to a short slug.
classify_reason_text() {
    local text="$1"
    if grep -qi "panic" <<< "$text"; then
        echo "BOOT_FAIL-kernel-panic"
    elif grep -qi "oops" <<< "$text"; then
        echo "BOOT_FAIL-oops"
    elif grep -qi "no console" <<< "$text"; then
        echo "BOOT_FAIL-no-console"
    elif grep -qi "Timeout\|did not reach init" <<< "$text"; then
        echo "BOOT_FAIL-timeout"
    elif grep -qi "TEST_DONE\|Init started" <<< "$text"; then
        echo "BOOT_FAIL-no-test-done"
    else
        echo "BOOT_FAIL-unknown"
    fi
}

# Classify BOOT=FAIL: use vmstatus FAIL_REASON first (most reliable),
# fall back to the Notes field in summary.txt.
classify_boot_fail() {
    local summary="$1" config="$2" arch="$3" vmstatus="$4"
    local reason=""
    if [[ -f "$vmstatus" ]]; then
        reason=$(grep '^FAIL_REASON=' "$vmstatus" | cut -d= -f2- || true)
    fi
    if [[ -z "$reason" ]]; then
        reason=$(awk -v c="$config" -v a="$arch" \
            '$0 !~ /^[[:space:]]/ && $1==c && $2==a { print; exit }' \
            "$summary")
    fi
    classify_reason_text "$reason"
}

# Read a key=value field from a vmstatus file; default to 0 if missing.
vmstat_field() {
    local file="$1" key="$2"
    grep "^${key}=" "$file" 2>/dev/null | cut -d= -f2 || echo 0
}

# Return 0 if sha256 is already present in archive_passed/ (any config/arch/version).
in_passed() {
    local f
    for f in "$PASSED_DIR"/kconfig-*-"$1".config; do
        [[ -f "$f" ]] && return 0
    done
    return 1
}

# Return 0 if sha256 is already present in archive_failed/.
in_failed() {
    local f
    for f in "$FAILED_DIR"/kconfig-*-"$1"-*.config; do
        [[ -f "$f" ]] && return 0
    done
    return 1
}

# Process reports newest-first so the most recent version wins in the filename.
while IFS= read -r -d '' report_dir; do
    dirname=$(basename "$report_dir")

    # Skip baseline symlinks (baseline, baseline-<label>, warnings-baseline-…)
    case "$dirname" in baseline|baseline-*|warnings-baseline*) continue ;; esac

    # Skip reports without kconfig files (pre-archive-feature runs)
    shopt -s nullglob
    kconfigs=("$report_dir"/kconfig-*.config)
    shopt -u nullglob
    [[ ${#kconfigs[@]} -eq 0 ]] && continue

    summary="$report_dir/summary.txt"
    [[ -f "$summary" ]] || continue

    # Extract kernel version: last vX.Y-rcN or vX.Y.Z component in dirname.
    # grep exits 1 when no match (e.g. old SHA-based dirname); || true prevents set -e from firing.
    version=$(grep -oE 'v[0-9]+\.[0-9]+(\.[0-9]+)?(-rc[0-9]+)?' <<< "$dirname" | tail -1 || true)
    if [[ -z "$version" ]]; then
        warn "Cannot extract version from $dirname — skipping"
        continue
    fi

    total_reports=$(( total_reports + 1 ))

    for kconfig_file in "${kconfigs[@]}"; do
        total_entries=$(( total_entries + 1 ))
        base=$(basename "$kconfig_file")          # kconfig-rand500config-x86_64.config

        # Parse config and arch from filename
        # Strip prefix kconfig- and suffix -arch.config
        noprefix="${base#kconfig-}"               # rand500config-x86_64.config
        arch="${noprefix##*-}"                    # x86_64.config
        arch="${arch%.config}"                    # x86_64
        config="${noprefix%-${arch}.config}"      # rand500config

        # Get SHA256 from the fingerprint table: match the line ending with this filename.
        # Fall back to computing it from the file itself for pre-archive-feature reports
        # where summary.txt has no fingerprint section.
        sha256=$(grep -m1 "${base}$" "$summary" | awk '{print $3}' || true)
        if [[ -z "$sha256" || ${#sha256} -ne 64 ]]; then
            sha256=$(sha256sum "$kconfig_file" | cut -d' ' -f1)
        fi
        if [[ -z "$sha256" || ${#sha256} -ne 64 ]]; then
            warn "$dirname: no valid SHA256 for $base — skipping"
            continue
        fi

        vmstatus="$report_dir/vmstatus-${config}-${arch}.txt"

        if [[ -f "$vmstatus" ]]; then
            boot=$(vmstat_field "$vmstatus" BOOT)
            tests_fail=$(vmstat_field "$vmstatus" TESTS_FAIL)
            tests_total=$(vmstat_field "$vmstatus" TESTS_TOTAL)
            kunit_fail=$(vmstat_field "$vmstatus" KUNIT_FAIL)
            kunit_pass=$(vmstat_field "$vmstatus" KUNIT_PASS)

            if [[ "$boot" == "PASS" && "$tests_fail" -eq 0 && "$kunit_fail" -eq 0 ]]; then
                total_pass=$(( total_pass + 1 ))
                if [[ -z "${PASS_PATH[$sha256]+set}" ]]; then
                    PASS_CONFIG[$sha256]="$config"
                    PASS_ARCH[$sha256]="$arch"
                    PASS_VERSION[$sha256]="$version"
                    PASS_PATH[$sha256]="$kconfig_file"
                fi
            elif [[ "$boot" == "PASS" && "$kunit_fail" -gt 0 ]]; then
                kunit_total=$(( kunit_pass + kunit_fail ))
                reason="KUNIT_FAIL-${kunit_fail}-of-${kunit_total}"
                total_fail=$(( total_fail + 1 ))
                if [[ -z "${FAIL_PATH[$sha256]+set}" ]]; then
                    FAIL_CONFIG[$sha256]="$config"; FAIL_ARCH[$sha256]="$arch"
                    FAIL_VERSION[$sha256]="$version"; FAIL_PATH[$sha256]="$kconfig_file"
                    FAIL_REASON[$sha256]="$reason"
                fi
            elif [[ "$boot" == "PASS" && "$tests_fail" -gt 0 ]]; then
                reason="TEST_FAIL-${tests_fail}-of-${tests_total}"
                total_fail=$(( total_fail + 1 ))
                if [[ -z "${FAIL_PATH[$sha256]+set}" ]]; then
                    FAIL_CONFIG[$sha256]="$config"; FAIL_ARCH[$sha256]="$arch"
                    FAIL_VERSION[$sha256]="$version"; FAIL_PATH[$sha256]="$kconfig_file"
                    FAIL_REASON[$sha256]="$reason"
                fi
            else
                reason=$(classify_boot_fail "$summary" "$config" "$arch" "$vmstatus")
                total_fail=$(( total_fail + 1 ))
                if [[ -z "${FAIL_PATH[$sha256]+set}" ]]; then
                    FAIL_CONFIG[$sha256]="$config"; FAIL_ARCH[$sha256]="$arch"
                    FAIL_VERSION[$sha256]="$version"; FAIL_PATH[$sha256]="$kconfig_file"
                    FAIL_REASON[$sha256]="$reason"
                fi
            fi
        else
            # No vmstatus: build-only or build failed
            build=$(get_build_status "$summary" "$config" "$arch")
            if [[ "$build" == "PASS" ]]; then
                # Build-only success (allmodconfig, randconfig, kunitrandconfig)
                total_pass=$(( total_pass + 1 ))
                if [[ -z "${PASS_PATH[$sha256]+set}" ]]; then
                    PASS_CONFIG[$sha256]="$config"
                    PASS_ARCH[$sha256]="$arch"
                    PASS_VERSION[$sha256]="$version"
                    PASS_PATH[$sha256]="$kconfig_file"
                fi
            elif [[ "$build" == "TIMEOUT" ]]; then
                total_fail=$(( total_fail + 1 ))
                if [[ -z "${FAIL_PATH[$sha256]+set}" ]]; then
                    FAIL_CONFIG[$sha256]="$config"; FAIL_ARCH[$sha256]="$arch"
                    FAIL_VERSION[$sha256]="$version"; FAIL_PATH[$sha256]="$kconfig_file"
                    FAIL_REASON[$sha256]="BUILD_TIMEOUT"
                fi
            else
                total_fail=$(( total_fail + 1 ))
                if [[ -z "${FAIL_PATH[$sha256]+set}" ]]; then
                    FAIL_CONFIG[$sha256]="$config"; FAIL_ARCH[$sha256]="$arch"
                    FAIL_VERSION[$sha256]="$version"; FAIL_PATH[$sha256]="$kconfig_file"
                    FAIL_REASON[$sha256]="BUILD_FAIL"
                fi
            fi
        fi
    done
done < <(find "$REPORT_ROOT" -mindepth 1 -maxdepth 1 \( -type d -o -type l \) \
         ! -name "baseline" ! -name "baseline-*" ! -name "warnings-baseline*" -print0 | sort -zr)

# Write archive_passed (additive: skip if already present; graduate from failed if needed).
# Never wipes — other clones may have contributed entries not visible in this reports/ dir.
written_pass=0
skipped_pass=0
for sha256 in "${!PASS_PATH[@]}"; do
    if in_passed "$sha256"; then
        skipped_pass=$(( skipped_pass + 1 ))
        continue
    fi
    src="${PASS_PATH[$sha256]}"
    [[ -f "$src" ]] || { warn "Source missing: $src"; continue; }
    # Graduate: remove any failed entry for this sha256 (config now known to pass)
    for f in "$FAILED_DIR"/kconfig-*-"${sha256}"-*.config; do
        [[ -f "$f" ]] && rm "$f"
    done
    dest="$PASSED_DIR/kconfig-${PASS_CONFIG[$sha256]}-${PASS_ARCH[$sha256]}-${PASS_VERSION[$sha256]}-${sha256}.config"
    cp "$src" "$dest"
    written_pass=$(( written_pass + 1 ))
done

# Write archive_failed (additive: only if not already passed or already tracked as failed).
# Checks on-disk state so entries from other clones are respected.
written_fail=0
skipped_fail=0
for sha256 in "${!FAIL_PATH[@]}"; do
    # passed wins — check both in-memory (this run) and on-disk (other clones)
    if [[ -n "${PASS_PATH[$sha256]+set}" ]] || in_passed "$sha256"; then
        continue
    fi
    if in_failed "$sha256"; then
        skipped_fail=$(( skipped_fail + 1 ))
        continue
    fi
    src="${FAIL_PATH[$sha256]}"
    [[ -f "$src" ]] || { warn "Source missing: $src"; continue; }
    dest="$FAILED_DIR/kconfig-${FAIL_CONFIG[$sha256]}-${FAIL_ARCH[$sha256]}-${FAIL_VERSION[$sha256]}-${sha256}-${FAIL_REASON[$sha256]}.config"
    cp "$src" "$dest"
    written_fail=$(( written_fail + 1 ))
done

info "Scanned $total_reports reports — $total_entries config entries ($total_pass pass, $total_fail fail)"
info "archive_passed: $written_pass added, $skipped_pass already present"
info "archive_failed: $written_fail added, $skipped_fail already present"

# Last non-empty line of a file, optionally limited to the final N lines.
last_nonempty_line() {
    local file="$1" n="${2:-}"
    if [[ -n "$n" ]]; then
        tail -"$n" "$file" | grep -v '^[[:space:]]*$' | tail -1 || true
    else
        grep -v '^[[:space:]]*$' "$file" | tail -1 || true
    fi
}

# Extract a one-line failure detail from report-dir files (120-char max).
# Returns empty string when files are absent or no relevant line is found.
get_fail_detail() {
    local reason="$1" rdir="$2" cfg="$3" arch="$4"
    [[ -z "$rdir" ]] && return
    local build_log="$rdir/build-${cfg}-${arch}.log"
    local dmesg_txt="$rdir/dmesg-${cfg}-${arch}.txt"
    local vmstatus="$rdir/vmstatus-${cfg}-${arch}.txt"
    local detail=""
    case "$reason" in
        BUILD_FAIL)
            [[ -f "$build_log" ]] && \
                detail=$(grep -m1 ' error:' "$build_log" || true)
            ;;
        BUILD_TIMEOUT)
            if [[ -f "$build_log" ]]; then
                detail=$(last_nonempty_line "$build_log" 20)
                [[ -n "$detail" ]] && detail="last: $detail"
            fi
            ;;
        BOOT_FAIL-kernel-panic)
            [[ -f "$dmesg_txt" ]] && \
                detail=$(grep -m1 'Kernel panic' "$dmesg_txt" || true)
            ;;
        BOOT_FAIL-oops)
            [[ -f "$dmesg_txt" ]] && \
                detail=$(grep -m1 'Oops\|\bBUG:' "$dmesg_txt" || true)
            ;;
        BOOT_FAIL-no-console)
            detail="no console output"
            ;;
        BOOT_FAIL-*)
            if [[ -f "$dmesg_txt" ]]; then
                detail=$(last_nonempty_line "$dmesg_txt")
                [[ -n "$detail" ]] && detail="last: $detail"
            fi
            ;;
        TEST_FAIL-*)
            if [[ -f "$vmstatus" ]]; then
                detail=$(grep '^FAILED_TESTS=' "$vmstatus" | cut -d= -f2- || true)
                [[ -n "$detail" ]] && detail="failed: $detail"
            fi
            ;;
        KUNIT_FAIL-*)
            [[ -f "$dmesg_txt" ]] && \
                detail=$(grep -m1 '^not ok' "$dmesg_txt" | sed 's/^not ok [0-9]* //' || true)
            ;;
    esac
    [[ ${#detail} -gt 120 ]] && detail="${detail:0:117}..."
    printf '%s' "$detail"
}

# Escape a string for use in an HTML attribute value.
html_attr_escape() {
    local s="$1"
    s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"; s="${s//\"/&quot;}"
    printf '%s' "$s"
}

# Generate index.txt and index.html inside each archive directory.
# Reads from the on-disk archive, so the index reflects entries from all clones.
# One row per (archive entry × report run): diff-friendly, self-contained rows.
generate_index() {
    local date_str
    date_str=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

    # ── sha → all report dirs (newest-first, deduplicated per summary.txt) ───────
    declare -A sha_rdirs=()   # sha -> newline-sep absolute paths, newest first
    declare -A sha_rcount=()  # sha -> integer run count
    # Scan reports/ in all kernel-test* sibling clones, not only this one
    local parent_dir sd
    parent_dir="$(dirname "$REPO_ROOT")"
    local -a all_report_roots=("$REPORT_ROOT")
    for sd in "$parent_dir"/kernel-test*/; do
        sd="${sd%/}"
        [[ "$sd" == "$REPO_ROOT" ]] && continue
        [[ -d "$sd/reports" ]] && all_report_roots+=("$sd/reports")
    done

    local rroot rd sm sha
    for rroot in "${all_report_roots[@]}"; do
        [[ -d "$rroot" ]] || continue
        while IFS= read -r -d '' rd; do
            case "$(basename "$rd")" in baseline|baseline-*|warnings-baseline*) continue ;; esac
            sm="$rd/summary.txt"
            [[ -f "$sm" ]] || continue
            while IFS= read -r sha; do
                [[ -z "$sha" ]] && continue
                if [[ -z "${sha_rdirs[$sha]+set}" ]]; then
                    sha_rdirs[$sha]="$rd"
                    sha_rcount[$sha]=1
                else
                    sha_rdirs[$sha]+=$'\n'"$rd"
                    sha_rcount[$sha]=$(( ${sha_rcount[$sha]} + 1 ))
                fi
            done < <(grep -oE '[0-9a-f]{64}' "$sm" | sort -u || true)
        done < <(find "$rroot" -mindepth 1 -maxdepth 1 \( -type d -o -type l \) \
                  ! -name baseline ! -name "baseline-*" ! -name "warnings-baseline*" -print0 | sort -zr)
    done

    # ── Cross-result: SHA sets present in each archive dir ───────────────────────
    declare -A passed_shas=() failed_shas=()
    local xf xsha
    shopt -s nullglob
    for xf in "$PASSED_DIR"/kconfig-*.config; do
        xsha=$(grep -oE '[0-9a-f]{64}' <<< "${xf##*/}" | head -1 || true)
        [[ -n "$xsha" ]] && passed_shas[$xsha]=1
    done
    for xf in "$FAILED_DIR"/kconfig-*-*.config; do
        xsha=$(grep -oE '[0-9a-f]{64}' <<< "${xf##*/}" | head -1 || true)
        [[ -n "$xsha" ]] && failed_shas[$xsha]=1
    done
    shopt -u nullglob

    # ── Render each archive dir ──────────────────────────────────────────────────
    local dir label
    for dir in "$PASSED_DIR" "$FAILED_DIR"; do
        [[ "$dir" == "$PASSED_DIR" ]] && label=PASSED || label=FAILED

        # Parse archive files → row tuples (one per report run that used this SHA):
        #   config|arch|version|reason|sha256|run_count|kconfig_file|report_dir_name
        local -a all_rows=()
        local f base rest sha256 reason version config_arch cfg arc kf rc
        local entry_count=0

        shopt -s nullglob
        local -a afiles=("$dir"/kconfig-*.config)
        shopt -u nullglob
        entry_count=${#afiles[@]}

        for f in "${afiles[@]}"; do
            base="${f##*/}"; base="${base#kconfig-}"; base="${base%.config}"
            sha256=$(grep -oE '[0-9a-f]{64}' <<< "$base" | head -1 || true)
            [[ -z "$sha256" ]] && continue
            rest="${base%%-${sha256}*}"
            reason="${base##*${sha256}}"; reason="${reason#-}"
            version=$(grep -oE 'v[0-9]+\.[0-9]+(\.[0-9]+)?(-rc[0-9]+)?$' <<< "$rest" || true)
            config_arch="${rest%-${version}}"
            cfg=""; arc=""
            for known in ${ARCHS_ALL:-x86_64 i386 arm64 riscv}; do
                if [[ "$config_arch" == *"-${known}" ]]; then
                    arc="$known"; cfg="${config_arch%-${known}}"; break
                fi
            done
            [[ -z "$arc" ]] && continue
            kf="${f##*/}"
            rc="${sha_rcount[$sha256]:-0}"

            if [[ -n "${sha_rdirs[$sha256]+set}" ]]; then
                local rd
                while IFS= read -r rd; do
                    all_rows+=("${cfg}|${arc}|${version}|${reason}|${sha256}|${rc}|${kf}|$(basename "$rd")|${rd}")
                done <<< "${sha_rdirs[$sha256]}"
            else
                # SHA not found in any clone's reports/ (contributed by another clone)
                all_rows+=("${cfg}|${arc}|${version}|${reason}|${sha256}|${rc}|${kf}||")
            fi
        done

        local total_rows sorted_rows=""
        total_rows=${#all_rows[@]}
        [[ $total_rows -gt 0 ]] && \
            sorted_rows=$(printf '%s\n' "${all_rows[@]}" | sort -t'|' -k1,1 -k2,2 -k3,3)
        local enriched_count=0 total_fail_rows=0

        # Dynamic column widths (minimums cover typical short names)
        local w_c=9 w_a=6 w_v=9 w_r=14
        if [[ -n "$sorted_rows" ]]; then
            local _c _a _v _r _rest
            while IFS='|' read -r _c _a _v _r _rest; do
                [[ -z "$_c" ]] && continue
                [[ ${#_c} -gt $w_c ]] && w_c=${#_c}
                [[ ${#_a} -gt $w_a ]] && w_a=${#_a}
                [[ ${#_v} -gt $w_v ]] && w_v=${#_v}
                [[ "$label" == FAILED && ${#_r} -gt $w_r ]] && w_r=${#_r}
            done <<< "$sorted_rows"
        fi

        local hdr_label
        [[ "$label" == PASSED ]] && hdr_label="Passed configs" || hdr_label="Failed configs"

        # ── index.txt ─────────────────────────────────────────────────────────────
        {
            printf '%s archive — %d entries, %d rows — generated %s\n\n' \
                "$hdr_label" "$entry_count" "$total_rows" "$date_str"
            if [[ "$label" == FAILED ]]; then
                printf "%-${w_c}s  %-${w_a}s  %-${w_v}s  %-${w_r}s  %-4s  %-9s  %-19s  %-52s  %s\n" \
                    CONFIG ARCH VERSION "FAILURE REASON" RUNS LINE TIMESTAMP "REPORT DIR" SHA256
            else
                printf "%-${w_c}s  %-${w_a}s  %-${w_v}s  %-4s  %-9s  %-19s  %-52s  %s\n" \
                    CONFIG ARCH VERSION RUNS LINE TIMESTAMP "REPORT DIR" SHA256
            fi
            local seplen=$(( w_c + w_a + w_v + 4 + 9 + 19 + 52 + 64 + 18 ))
            [[ "$label" == FAILED ]] && seplen=$(( seplen + w_r + 2 ))
            printf '─%.0s' $(seq 1 "$seplen"); printf '\n'

            if [[ -n "$sorted_rows" ]]; then
                local tc ta tv tr tsha trc tkf trd trd_abs badge rd_trunc line timestamp
                while IFS='|' read -r tc ta tv tr tsha trc tkf trd trd_abs; do
                    [[ -z "$tc" ]] && continue
                    badge=""
                    if [[ "$label" == PASSED && -n "${failed_shas[$tsha]+set}" ]]; then
                        badge=" [✗ also failed]"
                    elif [[ "$label" == FAILED && -n "${passed_shas[$tsha]+set}" ]]; then
                        badge=" [✓ also passed]"
                    fi
                    line=""
                    timestamp=""
                    if [[ -n "$trd" ]]; then
                        if [[ "$trd" == stable-rc-* ]]; then
                            line="stable-rc"
                        elif [[ "$trd" == stable-* ]]; then
                            line="stable"
                        elif [[ "$trd" == mainline-* ]]; then
                            line="mainline"
                        elif [[ "$trd" == next-* ]]; then
                            line="next"
                        fi
                        timestamp=$(grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}' \
                            <<< "$trd" || true)
                    fi
                    rd_trunc="${trd:0:52}"
                    if [[ "$label" == FAILED ]]; then
                        printf "%-${w_c}s  %-${w_a}s  %-${w_v}s  %-${w_r}s  %-4s  %-9s  %-19s  %-52s%s  %s\n" \
                            "$tc" "$ta" "$tv" "$tr" "$trc" "$line" "$timestamp" "$rd_trunc" "$badge" "$tsha"
                        total_fail_rows=$(( total_fail_rows + 1 ))
                        if [[ -n "$trd_abs" ]]; then
                            local detail
                            detail=$(get_fail_detail "$tr" "$trd_abs" "$tc" "$ta")
                            if [[ -n "$detail" ]]; then
                                printf '    -> %s\n' "$detail"
                                enriched_count=$(( enriched_count + 1 ))
                            fi
                        fi
                    else
                        printf "%-${w_c}s  %-${w_a}s  %-${w_v}s  %-4s  %-9s  %-19s  %-52s%s  %s\n" \
                            "$tc" "$ta" "$tv" "$trc" "$line" "$timestamp" "$rd_trunc" "$badge" "$tsha"
                    fi
                done <<< "$sorted_rows"
            fi
        } > "$dir/index.txt"

        # ── index.html ────────────────────────────────────────────────────────────
        unset seen_shas; declare -A seen_shas=()
        local hclass
        [[ "$label" == PASSED ]] && hclass=pass || hclass=fail
        {
            printf '<!DOCTYPE html>\n<html lang="en">\n<head><meta charset="utf-8">\n'
            printf '<title>Config archive \xe2\x80\x94 %s</title>\n' "$label"
            printf '<style>\n'
            printf 'body{font-family:monospace;margin:2em}\n'
            printf 'h1{font-size:1.1em}\n'
            printf 'table{border-collapse:collapse}\n'
            printf 'th,td{padding:4px 12px;text-align:left;border:1px solid #ccc}\n'
            printf 'th{background:#f0f0f0}\n'
            printf '.pass{color:#080}.fail{color:#c00}\n'
            printf '.sha{font-size:0.85em;color:#666}\n'
            printf '.badge-pass{color:#080;font-weight:bold}\n'
            printf '.badge-fail{color:#c00;font-weight:bold}\n'
            printf 'a{color:inherit}\n'
            printf 'td[title]{cursor:help}\n'
            printf '</style></head>\n<body>\n'
            printf '<h1>Config archive &mdash; <span class="%s">%s</span>' "$hclass" "$label"
            printf ' &nbsp;|&nbsp; %d entries, %d rows &nbsp;|&nbsp; generated %s</h1>\n' \
                "$entry_count" "$total_rows" "$date_str"
            printf '<table>\n'
            if [[ "$label" == FAILED ]]; then
                printf '<tr><th>Config</th><th>Arch</th><th>Version</th><th>Failure reason</th><th>Runs</th><th>Line</th><th>Timestamp</th><th>Report dir</th><th>Cross-result</th><th>Files</th><th>SHA256</th></tr>\n'
            else
                printf '<tr><th>Config</th><th>Arch</th><th>Version</th><th>Runs</th><th>Line</th><th>Timestamp</th><th>Report dir</th><th>Cross-result</th><th>Files</th><th>SHA256</th></tr>\n'
            fi
            if [[ -n "$sorted_rows" ]]; then
                local tc ta tv tr tsha trc tkf trd trd_abs tr_id rd_cell rd_link rd_root_inner badge_cell files_cell line timestamp
                while IFS='|' read -r tc ta tv tr tsha trc tkf trd trd_abs; do
                    [[ -z "$tc" ]] && continue
                    # Anchor on first row per SHA
                    tr_id=""
                    if [[ -z "${seen_shas[$tsha]+set}" ]]; then
                        tr_id=" id=\"${tsha}\""
                        seen_shas[$tsha]=1
                    fi
                    # Report dir cell — relative link depends on which clone the report lives in
                    rd_cell=""
                    rd_link=""
                    line=""
                    timestamp=""
                    if [[ -n "$trd_abs" ]]; then
                        rd_root_inner="$(dirname "$(dirname "$trd_abs")")"
                        if [[ "$rd_root_inner" == "$REPO_ROOT" ]]; then
                            rd_link="../../reports/${trd}"
                        else
                            rd_link="../../../$(basename "$rd_root_inner")/reports/${trd}"
                        fi
                        rd_cell="<a href=\"${rd_link}/\">${trd}</a>"
                        if [[ "$trd" == stable-rc-* ]]; then
                            line="stable-rc"
                        elif [[ "$trd" == stable-* ]]; then
                            line="stable"
                        elif [[ "$trd" == mainline-* ]]; then
                            line="mainline"
                        elif [[ "$trd" == next-* ]]; then
                            line="next"
                        fi
                        timestamp=$(grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}' \
                            <<< "$trd" || true)
                    fi
                    # Cross-result badge
                    badge_cell=""
                    if [[ "$label" == PASSED && -n "${failed_shas[$tsha]+set}" ]]; then
                        badge_cell="<a href=\"../archive_failed/index.html#${tsha}\"><span class=\"badge-fail\">&#10007;&nbsp;also&nbsp;failed</span></a>"
                    elif [[ "$label" == FAILED && -n "${passed_shas[$tsha]+set}" ]]; then
                        badge_cell="<a href=\"../archive_passed/index.html#${tsha}\"><span class=\"badge-pass\">&#10003;&nbsp;also&nbsp;passed</span></a>"
                    fi
                    # Files: config always; build.log + dmesg when present in any clone
                    files_cell="<a href=\"./${tkf}\">config</a>"
                    if [[ -n "$trd_abs" ]]; then
                        [[ -f "${trd_abs}/build-${tc}-${ta}.log" ]] && \
                            files_cell+=" &nbsp;<a href=\"${rd_link}/build-${tc}-${ta}.log\">build.log</a>"
                        [[ -f "${trd_abs}/dmesg-${tc}-${ta}.txt" ]] && \
                            files_cell+=" &nbsp;<a href=\"${rd_link}/dmesg-${tc}-${ta}.txt\">dmesg</a>"
                    fi
                    if [[ "$label" == FAILED ]]; then
                        local reason_td="<td class=\"fail\">$tr</td>"
                        if [[ -n "$trd_abs" ]]; then
                            local detail esc_detail
                            detail=$(get_fail_detail "$tr" "$trd_abs" "$tc" "$ta")
                            if [[ -n "$detail" ]]; then
                                esc_detail=$(html_attr_escape "$detail")
                                reason_td="<td class=\"fail\" title=\"${esc_detail}\">$tr</td>"
                            fi
                        fi
                        printf '<tr%s><td>%s</td><td>%s</td><td>%s</td>%s<td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td class="sha">%s</td></tr>\n' \
                            "$tr_id" "$tc" "$ta" "$tv" "$reason_td" "$trc" "$line" "$timestamp" "$rd_cell" "$badge_cell" "$files_cell" "$tsha"
                    else
                        printf '<tr%s><td>%s</td><td>%s</td><td class="pass">%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td class="sha">%s</td></tr>\n' \
                            "$tr_id" "$tc" "$ta" "$tv" "$trc" "$line" "$timestamp" "$rd_cell" "$badge_cell" "$files_cell" "$tsha"
                    fi
                done <<< "$sorted_rows"
            fi
            printf '</table>\n</body>\n</html>\n'
        } > "$dir/index.html"

        info "index: $label → $entry_count entries, $total_rows rows → $(basename "$dir")/index.{txt,html}"
        [[ "$label" == FAILED ]] && \
            info "enriched $enriched_count of $total_fail_rows failed rows with detail"
    done
}

generate_index

# ── Commit to data repo ───────────────────────────────────────────────────────

git -C "$DATA_REPO" add configs/archive_passed configs/archive_failed
if git -C "$DATA_REPO" diff --cached --quiet; then
    info "data repo: nothing new to commit"
else
    git -C "$DATA_REPO" commit -m "chore(config-archive): update archive indexes and configs"
fi
