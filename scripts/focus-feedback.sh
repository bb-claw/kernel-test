#!/bin/bash
# Short feedback on a focus run: what fails, what is new or fixed since the last one (KT-020).
#   focus-feedback.sh RUN_DIR   write RUN_DIR/focus-feedback.txt and print it (from report.sh)
#   focus-feedback.sh --stamp S  print the feedback of the run with RUN_STAMP S, never an older one
#   focus-feedback.sh           print the feedback of the newest focus run
#
# Reads the "ok|FAIL|skip: <check>: <text>" lines of the focus checks and the list of failed
# tests. Compares with the newest earlier focus run of the same label and architecture.
# It informs only: the exit code of the run comes from report.sh. Exit 2: nothing to report.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
CHECKS="$REPO_ROOT/tests/focus-checks.txt"
REPORT_DIR=${REPORT_DIR:-$HOME/git/kernel-test-data/reports}

version_of() { local n=${1##*/}; printf '%s\n' "${n##*_??-??-??-}"; }

# results FILE — "status<TAB>check<TAB>text" for every focus check in a serial log
results() {
    sed -nE 's/\r$//; s/^(ok|FAIL|skip): ((tcp|mptcp|io_uring|mount|overlay|pidfd|tty|perf|kernel)-[a-z0-9_-]+): (.*)$/\1\t\2\t\4/p' "$1"
}

# focus_runs — all report dirs with a focus run of architecture $1, oldest first
focus_runs() {
    local d
    for d in "$REPORT_DIR"/*/; do
        d=${d%/}
        [[ -L $d ]] && continue
        [[ -f $d/dmesg-focusconfig-$1.txt ]] && printf '%s %s\n' "$(report_stamp_of "$d")" "$d"
    done | sort | cut -d' ' -f2-
}

# prev_focus_run RUN_DIR ARCH — newest earlier focus run with the same label, or nothing
prev_focus_run() {
    local d prev='' label stamp
    label=$(report_label_of "$1"); stamp=$(report_stamp_of "$1")
    while IFS= read -r d; do
        [[ -n $d && $(report_label_of "$d") == "$label" ]] || continue
        [[ $(report_stamp_of "$d") < $stamp ]] && prev=$d
    done < <(focus_runs "$2")
    printf '%s\n' "$prev"
}

feedback_arch() {
    local run="$1" arch="$2" prev status check text others reason
    local -A old=()
    local new='' still='' fixed='' skipped='' line n_fail=0 n_new=0 n_all=0
    local log="$run/dmesg-focusconfig-$arch.txt" vm="$run/vmstatus-focusconfig-$arch.txt"

    prev=$(prev_focus_run "$run" "$arch")
    if [[ -n $prev ]]; then
        while IFS=$'\t' read -r status check text; do old[$check]=$status
        done < <(results "$prev/dmesg-focusconfig-$arch.txt")
        for check in $(sed -n 's/^FAILED_TESTS=//p' "$prev/vmstatus-focusconfig-$arch.txt" 2>/dev/null); do
            old[$check]=FAIL
        done
    fi

    printf 'Focus feedback: Linux %s on %s\n' "$(version_of "$run")" "$arch"
    if [[ -n $prev ]]; then
        printf 'Compared with:  %s, run of %s\n\n' "$(version_of "$prev")" "$(report_stamp_of "$prev" | cut -c1-10)"
    else
        printf 'Compared with:  nothing, this is the first focus run\n\n'
    fi

    if [[ ! -f $vm || ! -f $log ]]; then
        printf 'NOT TESTED: the kernel was not built or not started. See build-focusconfig-%s.log\n\n' "$arch"
        return
    fi
    reason=$(sed -n 's/^FAIL_REASON=//p' "$vm")
    [[ -n $reason ]] && printf 'STOPPED EARLY: %s\nChecks after that point did not run.\n\n' "$reason"

    while IFS=$'\t' read -r status check text; do
        n_all=$((n_all + 1))
        case "$status" in
            ok) [[ ${old[$check]:-} == FAIL ]] && fixed+="  $check"$'\n' ;;
            skip) n_all=$((n_all - 1)); skipped+="  $check: $text"$'\n' ;;
            FAIL)
                n_fail=$((n_fail + 1))
                line="  $check: $text"$'\n'"      $(known "$check")"$'\n'
                if [[ ${old[$check]:-} == FAIL ]]; then still+=$line
                else new+=$line; n_new=$((n_new + 1)); fi ;;
        esac
    done < <(results "$log")

    # Failed tests that are not focus checks (the 52 others)
    others=$(sed -n 's/^FAILED_TESTS=//p' "$vm" | tr ' ' '\n' | grep -vE '^5[1-6]0_focus-' || true)
    for check in $others; do
        n_fail=$((n_fail + 1)); n_all=$((n_all + 1))
        line="  $check: normal VM test"$'\n'"      see dmesg-focusconfig-$arch.txt"$'\n'
        if [[ ${old[$check]:-} == FAIL ]]; then still+=$line
        else new+=$line; n_new=$((n_new + 1)); fi
    done

    if [[ $n_all -eq 0 ]]; then
        printf 'NOT TESTED: no focus check ran. Is the program built? make programs\n\n'
        return
    fi
    printf 'Result: %d failed, %d of them new, %d checks passed\n\n' "$n_fail" "$n_new" "$((n_all - n_fail))"
    [[ -n $new ]]     && printf 'NEW failures:\n%s\n' "$new"
    [[ -n $still ]]   && printf 'Still failing:\n%s\n' "$still"
    [[ -n $fixed ]]   && printf 'Fixed since the last run:\n%s\n' "$fixed"
    [[ -n $skipped ]] && printf 'Not tested:\n%s\n' "$skipped"
    return 0
}

# known CHECK — reason and link, or what to do next
known() {
    awk -F' *[|] *' -v c="$1" '
        /^#/ { next }
        $1 == c { printf "known: %s\n      %s\n", $2, $3; found = 1; exit }
        END { if (!found) print "UNKNOWN: search the kernel lists, then add it to tests/focus-checks.txt" }' "$CHECKS"
}

feedback() {
    local run="$1" f arch any=0
    for f in "$run"/build-focusconfig-*.log; do
        [[ -f $f ]] || continue
        arch=${f##*focusconfig-}; arch=${arch%.log}
        feedback_arch "$run" "$arch"
        any=1
    done
    [[ $any -eq 1 ]]
}

if [[ ${1:-} == --stamp ]]; then
    dir_stamp=$(date -d "$2" +%Y-%m-%d_%H-%M-%S)   # as in lib/report.sh
    for d in "$REPORT_DIR"/*-"$dir_stamp"-*/; do
        [[ -f $d/focus-feedback.txt ]] || continue
        cat "$d/focus-feedback.txt"
        printf 'Report: %s\n' "${d%/}"
        exit 0
    done
    warn "NOT TESTED: this run stopped before its report"
    exit 2
elif [[ $# -ge 1 ]]; then
    feedback "$1" > "$1/focus-feedback.txt" || { rm -f "$1/focus-feedback.txt"; warn "no focus run in $1"; exit 2; }
    cat "$1/focus-feedback.txt"
else
    newest=$(for d in "$REPORT_DIR"/*/; do
        d=${d%/}
        if [[ ! -L $d && -f $d/focus-feedback.txt ]]; then printf '%s %s\n' "$(report_stamp_of "$d")" "$d"; fi
    done | sort | tail -1 | cut -d' ' -f2-)
    [[ -n $newest ]] || { warn "no focus run yet — run: make focus"; exit 2; }
    cat "$newest/focus-feedback.txt"
    printf 'Report: %s\n' "$newest"
fi
