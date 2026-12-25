#!/bin/bash
# KT-009 — VM tests must really test something under Toybox sh.
#
# CAPs: cap.vm-tests.toybox-safe
#
# Runs the real VM scripts on the host, under the host's sh and under the pinned
# Toybox sh when cache/toybox-x86_64 is present. The kernel log is replaced by a
# fixture. The static bans ($!, '! function', 'command -v') live in
# test-toybox-pitfalls.sh; 360_ns-setns needs root and is covered in the VM.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
CUSTOM="$REPO/tests/custom"
TOYBOX="$REPO/cache/toybox-x86_64"
tmpdir; WORK="$_LAST_TMPDIR"

SHELLS=("host")
if [[ -x $TOYBOX ]] && "$TOYBOX" true 2>/dev/null; then
    SHELLS+=("toybox")
else
    printf '  skip  %s not usable — host sh only\n' "$TOYBOX"
fi

# run_vm SHELL SCRIPT — sets OUT and RC. A hang shows up as RC=124.
run_vm() {
    local cmd=(/bin/sh)
    [[ $1 == toybox ]] && cmd=("$TOYBOX" sh)
    RC=0
    timeout 60 "${cmd[@]}" "$2" > "$WORK/out" 2>&1 < /dev/null || RC=$?
    OUT=$(cat "$WORK/out")
}

# with_log SCRIPT LOGFILE — copy of a VM script that reads LOGFILE, not dmesg.
with_log() {
    sed -e "s|^\( *\)dmesg > |\1cat '$2' > |" \
        -e "s|^CS_SYSFS=.*|CS_SYSFS=$WORK/no-sysfs|" "$CUSTOM/$1" > "$WORK/$1"
    grep -q "cat '$2' > " "$WORK/$1" || fail "$1: dmesg call not found, fixture not used"
}

printf '[    0.000000] Linux version 7.4.0-rc5 (ci) #1\n[    0.1] clocksource: Switched to clocksource tsc\n' > "$WORK/clean"
{ cat "$WORK/clean"; echo '[    1.0] BUG: kernel NULL pointer dereference'; } > "$WORK/bug"
{ cat "$WORK/clean"; echo '[    1.0] Oops: 0002 [#1] SMP'; }                  > "$WORK/oops-x86"
{ cat "$WORK/clean"; echo '[    1.0] Oops [#1]'; }                            > "$WORK/oops-riscv"
{ cat "$WORK/clean"; echo '[    1.0] WARNING: CPU: 0 at x.c:1'; }             > "$WORK/warn"
: > "$WORK/empty"
# Well above the 64 KB pipe buffer: 'printf "$VAR" | grep' would hang here.
{ cat "$WORK/clean"; for ((i = 0; i < 4000; i++)); do echo "[    2.0] filler line $i of a long kernel log"; done; } > "$WORK/big"

for sh in "${SHELLS[@]}"; do
    begin_test "signals are delivered and the exit status is checked ($sh sh)"
    run_vm "$sh" "$CUSTOM/160_signal.sh"
    assert_eq "$RC" 0 "160_signal passes"
    assert_contains "$OUT" "ok: SIGTERM terminates background process (status 143)" "SIGTERM verified"
    assert_contains "$OUT" "ok: SIGKILL terminates background process (status 137)" "SIGKILL verified"
    assert_contains "$OUT" "ok: SIGUSR1 terminates background process (status 138)" "SIGUSR1 verified"

    begin_test "a target that dies without the signal is a failure ($sh sh)"
    # shellcheck disable=SC2016  # literal text of the VM script
    sed "s/'exec sleep 60'/'sleep 1; exit 0'/; s|if /bin/kill \"-\$1\" \"\$target\"; then|if true; then|" \
        "$CUSTOM/160_signal.sh" > "$WORK/160_nosignal.sh"
    run_vm "$sh" "$WORK/160_nosignal.sh"
    assert_eq "$RC" 1 "undelivered signal fails the test"
    assert_contains "$OUT" "FAIL: SIGTERM: target exited with status 0, expected 143" "failure names the status"

    begin_test "background child exit status is checked ($sh sh)"
    run_vm "$sh" "$CUSTOM/130_fork-exec.sh"
    assert_eq "$RC" 0 "130_fork-exec passes"
    assert_contains "$OUT" "ok: background child exit status" "exit status verified"

    begin_test "kernel log is really scanned ($sh sh)"
    with_log 030_check-dmesg.sh "$WORK/clean"; run_vm "$sh" "$WORK/030_check-dmesg.sh"
    assert_eq "$RC" 0 "clean log passes"
    assert_contains "$OUT" "ok: no kernel BUG" "clean log is scanned, not skipped"
    for bad in bug oops-x86 oops-riscv; do
        with_log 030_check-dmesg.sh "$WORK/$bad"; run_vm "$sh" "$WORK/030_check-dmesg.sh"
        assert_eq "$RC" 1 "$bad fails the test"
    done
    with_log 030_check-dmesg.sh "$WORK/warn"; run_vm "$sh" "$WORK/030_check-dmesg.sh"
    assert_eq "$RC" 0 "WARNING alone does not fail"
    assert_contains "$OUT" "info: 1 WARNING(s)" "WARNING is reported"
    with_log 030_check-dmesg.sh "$WORK/empty"; run_vm "$sh" "$WORK/030_check-dmesg.sh"
    assert_eq "$RC" 0 "empty log does not fail"
    assert_contains "$OUT" "skip: dmesg produced no output" "empty log is a visible skip"

    begin_test "a log above 64 KB does not hang ($sh sh)"
    with_log 030_check-dmesg.sh "$WORK/big"; run_vm "$sh" "$WORK/030_check-dmesg.sh"
    assert_eq "$RC" 0 "030_check-dmesg finishes"

    begin_test "clocksource falls back to the kernel log ($sh sh)"
    with_log 090_check-clocksource.sh "$WORK/clean"; run_vm "$sh" "$WORK/090_check-clocksource.sh"
    assert_eq "$RC" 0 "clocksource in log passes"
    assert_contains "$OUT" "ok: clocksource active" "clocksource found, not skipped"
    grep -v clocksource "$WORK/clean" > "$WORK/nocs"
    with_log 090_check-clocksource.sh "$WORK/nocs"; run_vm "$sh" "$WORK/090_check-clocksource.sh"
    assert_eq "$RC" 1 "no clocksource fails"
done

begin_test "a kernel without a working sleep is a skip, not a failure"
# i386 with CONFIG_COMPAT_32BIT_TIME=n: Toybox sleep fails at once.
mkdir -p "$WORK/nosleep"
printf '#!/bin/sh\nexit 1\n' > "$WORK/nosleep/sleep"
chmod +x "$WORK/nosleep/sleep"
# shellcheck disable=SC2016  # literal text of the VM script
sed -e '/ns-enabled/d' -e 's|^NS_UTS=.*|NS_UTS=true|; s|-x "$NS_UTS"|-n "$NS_UTS"|' \
    -e "s|^NS_NET=.*|NS_NET=$WORK/none|" "$CUSTOM/360_ns-setns.sh" > "$WORK/360_ns-setns.sh"
for s in "$CUSTOM/130_fork-exec.sh" "$CUSTOM/160_signal.sh" "$WORK/360_ns-setns.sh"; do
    RC=0
    OUT=$(PATH="$WORK/nosleep:$PATH" timeout 60 /bin/sh "$s" 2>&1 < /dev/null) || RC=$?
    assert_eq "$RC" 0 "$(basename "$s") does not fail"
done
assert_contains "$OUT" "skip: setns: foreign UTS namespace not tested" "360_ns-setns skip is visible"

finish
