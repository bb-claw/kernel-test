#!/bin/bash
# Check own kernel patches on the newest stable-rc and count the good rcs per patch (KT-019).
#   patch-rc.sh check     make patch-rc [TOPIC=...] [SERIES=7.3] [FORCE=1]
#   patch-rc.sh status    make patch-rc-status [TOPIC=...]     read-only
#
# A patch takes part when PATCH_DIR/<topic>/ has two files:
#   rc-check.conf   KEY=VALUE lines, parsed, never sourced:
#                     BRANCH=<branch in PATCH_TREE>   required
#                     COMMITS=1        number of commits on the branch that make up the patch
#                     VM_CONFIG=defconfig   VM_ARCHS=x86_64    what the VM tests run on
#                     PRIVATE=0        1 = keep the results out of the (public) data repo
#   rc-repro.sh     called as: rc-repro.sh SRC OUT   (JOBS is set). Its last line is
#                   "BUG: yes" or "BUG: no"; anything else means "could not be tested".
# It informs only. Exit: 0 all checked, 1 a patch failed, 2 something could not be tested.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"

# Variables given to our make (TOPIC=, V=, ...) must not reach the kernel builds.
unset MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

PATCH_TREE=${PATCH_TREE:-$HOME/git/linux-dev}
PATCH_DIR=${PATCH_DIR:-$PATCH_TREE/.work}
DATA_REPO=${DATA_REPO:-$HOME/git/kernel-test-data}
PATCH_RC_CACHE=${PATCH_RC_CACHE:-$HOME/.cache/kernel-test-patch-rc}
STABLE_RC_URL=${STABLE_RC_URL:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux-stable-rc.git}
REPRO_TIMEOUT=${REPRO_TIMEOUT:-1800}
GOOD_RCS=3
TOPIC=${TOPIC:-}
SERIES=${SERIES:-}
FORCE=${FORCE:-0}

# ── Topics ────────────────────────────────────────────────────────────────────

# load_conf TOPIC — set BRANCH COMMITS VM_CONFIG VM_ARCHS PRIVATE STORE PATCH_ID.
# Returns 1 and sets CONF_ERROR when the topic cannot be used.
load_conf() {
    local topic="$1" key val a file="$PATCH_DIR/$1/rc-check.conf"
    BRANCH='' COMMITS=1 VM_CONFIG=defconfig VM_ARCHS=x86_64 PRIVATE=0 PATCH_ID='' CONF_ERROR=''
    [[ $topic =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { CONF_ERROR="invalid topic name"; return 1; }
    [[ -f $file ]] || { CONF_ERROR="no $file"; return 1; }
    while IFS='=' read -r key val || [[ -n $key ]]; do
        case "$key" in
            ''|'#'*)   ;;
            BRANCH)    BRANCH=$val ;;
            COMMITS)   COMMITS=$val ;;
            VM_CONFIG) VM_CONFIG=$val ;;
            VM_ARCHS)  VM_ARCHS=$val ;;
            PRIVATE)   PRIVATE=$val ;;
            *)         CONF_ERROR="rc-check.conf: unknown key '$key'"; return 1 ;;
        esac
    done < "$file"
    [[ $COMMITS =~ ^[1-9][0-9]*$ && $PRIVATE =~ ^[01]$ && $VM_CONFIG =~ ^[a-z0-9]+$ && -n $VM_ARCHS ]] \
        || { CONF_ERROR="rc-check.conf: invalid value"; return 1; }
    for a in $VM_ARCHS; do
        case "$a" in x86_64|i386|arm64|riscv) ;; *) CONF_ERROR="rc-check.conf: unknown arch '$a'"; return 1 ;; esac
    done
    # Full ref: a file of the same name in the tree would make the short name ambiguous.
    git -C "$PATCH_TREE" rev-parse -q --verify "refs/heads/$BRANCH~$COMMITS" >/dev/null 2>&1 \
        || { CONF_ERROR="branch '$BRANCH' with $COMMITS commit(s) not found in $PATCH_TREE"; return 1; }
    # Without context lines, so that a plain rebase is not taken for new code.
    PATCH_ID=$(patch_diff -U0 | git patch-id --stable | cut -d' ' -f1)
    [[ -n $PATCH_ID ]] || { CONF_ERROR="the patch on '$BRANCH' is empty"; return 1; }
    STORE="$DATA_REPO/patches/$topic"
    [[ $PRIVATE == 0 ]] || STORE="$PATCH_DIR/$topic/rc-results"
}

patch_diff() { git -C "$PATCH_TREE" diff-tree -p --binary "$@" "refs/heads/$BRANCH~$COMMITS" "refs/heads/$BRANCH"; }

list_topics() {
    local f
    if [[ -n $TOPIC ]]; then printf '%s\n' "$TOPIC"; return; fi
    for f in "$PATCH_DIR"/*/rc-check.conf; do
        [[ ! -f $f ]] || basename "$(dirname "$f")"
    done
}

# ── Results ───────────────────────────────────────────────────────────────────

# get FILE KEY — value of KEY in a KEY=VALUE file, empty when absent.
get() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1 || true; }

# results — result files of the loaded topic, oldest rc first (~ sorts -rcN before the release).
results() {
    local f
    for f in "$STORE"/*/result.txt; do
        [[ ! -f $f ]] || printf '%s %s\n' "$(get "$f" RC | sed 's/-rc/~rc/')" "$f"
    done | sort -V | cut -d' ' -f2-
}

result_text() {
    case "$1" in
        GOOD)           echo "good" ;;
        FAILED)         echo "FAILED" ;;
        NOT_AFFECTED)   echo "not affected" ;;
        NEEDS_BACKPORT) echo "needs backport" ;;
        RC_BROKEN)      echo "rc broken" ;;
        *)              echo "not tested" ;;
    esac
}

# count_good — set GOOD (stable versions with a good rc), OLD_CODE (of these, only with older
# code), FAILS and LAST. -rc1 and -rc2 of one version count once. Nothing ever resets the count.
count_good() {
    local f rc res ver
    declare -A good=() current=()
    FAILS='' LAST=''
    while IFS= read -r f; do
        rc=$(get "$f" RC) res=$(get "$f" RESULT) ver=${rc%%-*}
        LAST="${rc#v} $(result_text "$res")"
        case "$res" in
            GOOD)   good[$ver]=1
                    if [[ $(get "$f" PATCH_ID) == "$PATCH_ID" ]]; then current[$ver]=1; fi ;;
            FAILED) FAILS+="${rc#v}: $(get "$f" REASON)"$'\n' ;;
        esac
    done < <(results)
    GOOD=${#good[@]}
    OLD_CODE=$(( GOOD - ${#current[@]} ))
}

print_status() {
    local topic="$1" verdict line
    count_good
    verdict="READY"
    [[ $GOOD -ge $GOOD_RCS ]] || verdict="NOT READY, needs $(( GOOD_RCS - GOOD )) more"
    printf '  %-20s %d of %d good rcs   %-26s %s\n' "$topic" "$GOOD" "$GOOD_RCS" "$verdict" "${LAST:-not checked yet}"
    [[ $OLD_CODE -eq 0 ]] || printf '  %-20s   %d of the good rcs belong(s) to older code of this patch\n' '' "$OLD_CODE"
    while IFS= read -r line; do
        [[ -z $line ]] || printf '  %-20s   failed on %s\n' '' "$line"
    done <<< "$FAILS"
}

# write_table TOPIC — result table for the mail, in a file of its own. No results, no file.
write_table() {
    local f res note out="$PATCH_DIR/$1/rc-results.txt"
    if ! grep -qsxE 'RESULT=(GOOD|FAILED)' "$STORE"/*/result.txt; then rm -f "$out"; return; fi
    {
        printf 'Results on stable-rc releases:\n\n'
        printf '  %-14s %-14s %-12s %s\n' "release" "without patch" "with patch" "VM tests with patch"
        while IFS= read -r f; do
            res=$(get "$f" RESULT) note=''
            case "$res" in GOOD|FAILED) ;; *) continue ;; esac
            [[ $(get "$f" PATCH_ID) == "$PATCH_ID" ]] || note=" (older version of this patch)"
            printf '  %-14s %-14s %-12s %s%s\n' "$(get "$f" RC)" "bug" \
                "$( [[ $(get "$f" BUG_WITH) == no ]] && echo "no bug" || echo "bug" )" "$(get "$f" VM)" "$note"
        done < <(results)
    } > "$out"
}

# ── Sources: own shallow clone, one clean and one patched worktree ───────────

# fetch_series SERIES — fetch the branch tip; sets RC and RC_COMMIT, returns 1 if it is not an rc.
fetch_series() {
    local g=(git -C "$PATCH_RC_CACHE/linux")
    info "Fetching linux-$1.y"
    "${g[@]}" fetch -q --depth=1 "$STABLE_RC_URL" "linux-$1.y" || die "Could not fetch linux-$1.y from $STABLE_RC_URL"
    RC_COMMIT=$("${g[@]}" rev-parse FETCH_HEAD)
    mkdir -p "$PATCH_RC_CACHE/version"
    "${g[@]}" show "$RC_COMMIT:Makefile" > "$PATCH_RC_CACHE/version/Makefile"
    RC=$(KERNEL_TREE="$PATCH_RC_CACHE/version" read_kernel_makefile_version)
    [[ $RC =~ ^v[0-9.]+-rc[0-9]+$ ]]
}

prepare_sources() {
    local heads s w
    if [[ ! -d $PATCH_RC_CACHE/linux/.git ]]; then
        git init -q "$PATCH_RC_CACHE/linux"
        git -C "$PATCH_RC_CACHE/linux" config gc.auto 0
    fi
    if [[ -n $SERIES ]]; then
        [[ $SERIES =~ ^[0-9]+\.[0-9]+$ ]] || die "SERIES must look like 7.3, got: $SERIES"
        fetch_series "$SERIES" || die "linux-$SERIES.y is at $RC, which is not an rc"
    else
        heads=$(git ls-remote --heads "$STABLE_RC_URL" 'linux-*.y') || die "Could not reach $STABLE_RC_URL"
        # A new series starts without an rc, so also look at the one before it.
        s=$(sed -n 's@.*refs/heads/linux-\([0-9]*\.[0-9]*\)\.y$@\1@p' <<< "$heads" | sort -rV | head -2)
        [[ -n $s ]] || die "No stable-rc branches found in $STABLE_RC_URL"
        for w in $s; do
            if fetch_series "$w"; then SERIES=$w; break; fi
            info "linux-$w.y is at $RC, which is not an rc"
        done
        [[ -n $SERIES ]] || die "The two newest series have no rc — select one with SERIES="
    fi
    for w in clean patched; do
        [[ -e $PATCH_RC_CACHE/$w/.git ]] \
            || git -C "$PATCH_RC_CACHE/linux" worktree add -q -f --detach "$PATCH_RC_CACHE/$w" "$RC_COMMIT"
    done
    info "Newest stable-rc: $RC (${RC_COMMIT:0:12})"
}

reset_tree() {
    git -C "$1" reset -q --hard "$RC_COMMIT"
    git -C "$1" clean -qfdx
}

# ── The checks ────────────────────────────────────────────────────────────────

# reproduce LABEL SRC — run the reproducer; sets BUG to yes, no or unknown.
reproduce() {
    local label="$1" src="$2" last
    rm -rf "$RUN/out"
    ( cd "$RUN" && JOBS=$(nproc) CCACHE_DIR="$PATCH_RC_CACHE/ccache" \
        timeout "$REPRO_TIMEOUT" bash "$PATCH_DIR/$topic/rc-repro.sh" "$src" "$RUN/out" ) \
        < /dev/null > "$RUN/logs/repro-$label.log" 2>&1 || true
    rm -rf "$RUN/out"
    last=$(tail -n 1 "$RUN/logs/repro-$label.log" | tr -d '\r')
    case "$last" in
        "BUG: yes") BUG=yes ;;
        "BUG: no")  BUG=no ;;
        *)          BUG=unknown ;;
    esac
    info "[$topic] reproducer $label the patch: bug $BUG"
}

# vm_one LABEL SRC ARCH — build, boot and test one kernel. Writes the failures (build, boot, kunit,
# test names), one per line, to LABEL-ARCH.fails; "setup" when the harness itself broke.
vm_one() {
    local label="$1" src="$2" arch="$3" st vm
    local b="vm-$label" fails="$RUN/$1-$3.fails" d="$RUN/vm-$1/$VM_CONFIG-$3"
    echo setup > "$fails"
    cd "$RUN"
    # build.sh puts $PWD in front of BUILD_DIR, so it stays relative.
    export KERNEL_TREE="$src" BUILD_DIR="$b" CACHE_DIR="$BUSYBOX_DIR" CCACHE_DIR="$PATCH_RC_CACHE/ccache" \
        CCACHE_MAX_SIZE=10G NO_CONFIG_CACHE=1 SEED_CONFIG='' CANARY=0 V=0 \
        RUN_STAMP="$STAMP" TIMEOUT="${TIMEOUT:-360}" BUILD_TIMEOUT="${BUILD_TIMEOUT:-1800}" PARALLEL_BUILDS="$ARCH_COUNT"
    if ! "$REPO_ROOT/lib/build.sh" "$VM_CONFIG" "$arch"; then
        st=$(get "$d/build.status" STATUS)
        if [[ $st == FAIL ]]; then echo build > "$fails"; fi
    elif "$REPO_ROOT/lib/initramfs.sh" "$VM_CONFIG" "$arch"; then
        "$REPO_ROOT/lib/vm.sh" "$VM_CONFIG" "$arch" || true
        vm="$d/vm.status"
        if [[ $(get "$vm" BOOT) == FAIL ]]; then
            echo boot > "$fails"
        elif [[ $(get "$vm" BOOT) == PASS && $(get "$vm" TESTS_PASS) -gt 0 ]]; then
            { get "$vm" FAILED_TESTS | tr ' ' '\n' | sed '/^$/d'
              if [[ $(get "$vm" KUNIT_FAIL) -gt 0 ]]; then echo kunit; fi; } > "$fails"
        fi
        printf '%s %s/%s' "$arch" "$(get "$vm" TESTS_PASS)" "$(get "$vm" TESTS_TOTAL)" > "$RUN/$label-$arch.count"
        cp "$d/dmesg.txt" "$RUN/logs/dmesg-$label-$arch.txt" 2>/dev/null || true
    fi
    cp "$d/build.log" "$RUN/logs/build-$label-$arch.log" 2>/dev/null || true
}

# vm_all LABEL SRC — vm_one for every arch at the same time.
vm_all() {
    local a pids=()
    info "[$topic] VM tests $1: $VM_CONFIG on $VM_ARCHS"
    for a in $VM_ARCHS; do
        ( vm_one "$1" "$2" "$a" ) >> "$RUN/logs/vm-$1-$a.log" 2>&1 & pids+=("$!")
    done
    for a in "${pids[@]}"; do wait "$a" || true; done
}

# judge_vm — compare the VM tests of the patched kernel with the unpatched one; sets RESULT, REASON.
judge_vm() {
    local a new bad='' setup=''
    VM=''
    for a in $VM_ARCHS; do
        VM+="${VM:+, }$(cat "$RUN/with-$a.count" 2>/dev/null || echo "$a: not booted")"
        if grep -qx setup "$RUN/with-$a.fails"; then setup+=" $a"; fi
        if [[ -s $RUN/with-$a.fails ]]; then bad+=" $a"; fi
    done
    if [[ -n $setup ]]; then RESULT=NOT_TESTED REASON="the VM tests did not run on$setup"; return; fi
    if [[ -z $bad ]]; then RESULT=GOOD REASON="bug reproduced, fixed by the patch, VM tests pass"; return; fi

    info "[$topic] failures with the patch — running the same VM tests without it"
    VM_ARCHS=${bad# } vm_all without "$PATCH_RC_CACHE/clean"
    RESULT=RC_BROKEN REASON="the VM tests also fail without the patch on$bad"
    for a in $bad; do
        if grep -qx setup "$RUN/without-$a.fails"; then
            RESULT=NOT_TESTED REASON="the VM tests did not run without the patch on $a"
        elif ! grep -qxE 'build|boot' "$RUN/without-$a.fails"; then
            new=$(grep -vxFf "$RUN/without-$a.fails" "$RUN/with-$a.fails" | tr '\n' ' ' || true)
            if [[ -n $new ]]; then RESULT=FAILED REASON="only with the patch, on $a: ${new% }"; return; fi
        fi
    done
}

# check_topic — sets RESULT, REASON, BUG_WITHOUT, BUG_WITH, VM for the loaded topic.
check_topic() {
    BUG_WITHOUT=unknown BUG_WITH=unknown VM=''
    reset_tree "$PATCH_RC_CACHE/clean"
    reset_tree "$PATCH_RC_CACHE/patched"

    reproduce without "$PATCH_RC_CACHE/clean"; BUG_WITHOUT=$BUG
    case "$BUG" in
        no)      RESULT=NOT_AFFECTED REASON="the bug does not occur without the patch"; return ;;
        unknown) RESULT=NOT_TESTED REASON="the reproducer gave no answer without the patch"; return ;;
    esac
    patch_diff > "$RUN/patch.diff"
    if ! git -C "$PATCH_RC_CACHE/patched" apply --index "$RUN/patch.diff" > "$RUN/logs/apply.log" 2>&1; then
        RESULT=NEEDS_BACKPORT REASON="the bug is there, but the patch does not apply"; return
    fi
    reproduce with "$PATCH_RC_CACHE/patched"; BUG_WITH=$BUG
    case "$BUG" in
        yes)     RESULT=FAILED REASON="the bug still occurs with the patch"; return ;;
        unknown) RESULT=NOT_TESTED REASON="the reproducer gave no answer with the patch"; return ;;
    esac
    vm_all with "$PATCH_RC_CACHE/patched"
    judge_vm
}

# store_result — replace the result of this rc and commit it. Neither patch nor mail text is stored.
store_result() {
    local dir="$STORE/$RC"
    # A broken setup says nothing about the patch, so it must not hide a real result.
    if [[ $RESULT == NOT_TESTED && -f $dir/result.txt && $(get "$dir/result.txt" RESULT) != NOT_TESTED ]]; then
        warn "[$topic] keeping the earlier result for $RC; logs of this run: $RUN/logs"
        KEEP_RUN=1
        return
    fi
    rm -rf "$dir"
    mkdir -p "$dir"
    cp "$RUN"/logs/* "$dir/"
    {
        printf 'RC=%s\nRC_COMMIT=%s\nRESULT=%s\nREASON=%s\n' "$RC" "$RC_COMMIT" "$RESULT" "$REASON"
        printf 'PATCH_ID=%s\nBUG_WITHOUT=%s\nBUG_WITH=%s\n' "$PATCH_ID" "$BUG_WITHOUT" "$BUG_WITH"
        printf 'VM_CONFIG=%s\nVM=%s\nDATE=%s\n' "$VM_CONFIG" "$VM" "$STAMP"
    } > "$dir/result.txt"
    [[ $PRIVATE == 0 ]] || return 0
    git -C "$DATA_REPO" add -f "patches/$topic"
    git -C "$DATA_REPO" diff --cached --quiet -- "patches/$topic" \
        || git -C "$DATA_REPO" commit -q -m "chore(patches): $topic on $RC: $(result_text "$RESULT")" -- "patches/$topic" \
        || die "Could not commit the result in $DATA_REPO"
}

# ── Commands ──────────────────────────────────────────────────────────────────

cmd_status() {
    local t rc=0
    [[ ${#TOPICS[@]} -gt 0 ]] || { echo "No waiting patches: no */rc-check.conf in $PATCH_DIR"; return 0; }
    for t in "${TOPICS[@]}"; do
        if load_conf "$t"; then print_status "$t"; else printf '  %-20s ERROR: %s\n' "$t" "$CONF_ERROR"; rc=2; fi
    done
    return $rc
}

cmd_check() {
    local old failed=0 untested=0
    [[ ${#TOPICS[@]} -gt 0 ]] || die "No waiting patches: no */rc-check.conf in $PATCH_DIR"
    [[ -d $DATA_REPO/.git ]] || die "DATA_REPO is not a git repository: $DATA_REPO"
    mkdir -p "$PATCH_RC_CACHE"
    exec 9> "$PATCH_RC_CACHE/.lock"
    flock -n 9 || die "Another make patch-rc is running"
    BUSYBOX_DIR="$REPO_ROOT/cache"
    STAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    prepare_sources

    for topic in "${TOPICS[@]}"; do
        if ! load_conf "$topic"; then
            warn "[$topic] not tested: $CONF_ERROR"; untested=1; continue
        fi
        old="$STORE/$RC/result.txt"
        if [[ $FORCE != 1 && $(get "$old" RC_COMMIT) == "$RC_COMMIT" && $(get "$old" PATCH_ID) == "$PATCH_ID" ]]; then
            case "$(get "$old" RESULT)" in
                GOOD|NOT_AFFECTED|NEEDS_BACKPORT)
                    info "[$topic] already checked on $RC: $(result_text "$(get "$old" RESULT)") (FORCE=1 repeats it)"
                    write_table "$topic"
                    continue ;;
            esac
        fi
        RUN="$PATCH_RC_CACHE/run/$topic" KEEP_RUN=0
        ARCH_COUNT=$(wc -w <<< "$VM_ARCHS")
        rm -rf "$RUN"
        mkdir -p "$RUN/logs"
        check_topic
        case "$RESULT" in
            FAILED)               failed=1 ;;
            NOT_TESTED|RC_BROKEN) untested=1 ;;
        esac
        info "[$topic] $RC: $(result_text "$RESULT") — $REASON"
        store_result
        write_table "$topic"
        [[ $KEEP_RUN == 1 ]] || rm -rf "$RUN"
    done
    echo
    cmd_status || untested=1
    [[ $failed == 0 ]] || return 1
    [[ $untested == 0 ]] || return 2
}

mapfile -t TOPICS < <(list_topics)
case "${1:-}" in
    check)  cmd_check ;;
    status) cmd_status ;;
    *)      sed -n '2,4s/^# //p' "$0"; exit 2 ;;
esac
