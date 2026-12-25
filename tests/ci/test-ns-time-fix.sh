#!/bin/bash
# Tests for the ns-time vDSO seqlock fix (QEMU 11.x riscv TCG hang).
# Strategy:
#   1. Static grep — verify cmd_offset() uses a raw syscall, not bare
#      clock_gettime(), and tries the 64-bit syscall first for i386.
#   2. x86_64 integration — run ns-time-gcc offset end-to-end; assert exit 0
#      and "+100s offset applied ok" in output. Skip gracefully when
#      CLONE_NEWTIME is not permitted on the host (no CAP_SYS_ADMIN).
#   3. shellcheck — this file is clean.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

NS_TIME_GCC="$REPO/tests/ns/bin/x86_64/ns-time-gcc"
NS_TIME_SRC="$REPO/tests/ns/ns-time.c"

# ── Static analysis ───────────────────────────────────────────────────────────

begin_test "ns-time.c: cmd_offset reads the clock with a raw syscall, not clock_gettime()"
# The bare clock_gettime() call would spin under QEMU 11.x.
if grep -q 'raw_monotonic_sec(&sec)' < <(grep -A 80 'static int cmd_offset' "$NS_TIME_SRC") \
    && grep -q 'syscall(SYS_clock_gettime,' "$NS_TIME_SRC"; then
    pass "cmd_offset uses the raw syscall helper"
else
    fail "raw syscall helper not used in cmd_offset — vDSO bypass missing"
fi

begin_test "ns-time.c: tries clock_gettime64 first (i386, CONFIG_COMPAT_32BIT_TIME=n)"
line64=$(grep -n 'syscall(SYS_clock_gettime64,' "$NS_TIME_SRC" | head -1 | cut -d: -f1 || true)
line32=$(grep -n 'syscall(SYS_clock_gettime,' "$NS_TIME_SRC" | head -1 | cut -d: -f1 || true)
if [[ -n $line64 && -n $line32 && $line64 -lt $line32 ]]; then
    pass "clock_gettime64 is tried before the time32 syscall"
else
    fail "clock_gettime64 missing or tried after the time32 syscall"
fi

begin_test "ns-time.c: cmd_offset child has no bare clock_gettime() call"
# The bare clock_gettime() was the hang trigger; it must not appear in cmd_offset.
bare_count=$(grep -A 80 'static int cmd_offset' "$NS_TIME_SRC" \
    | grep -c 'clock_gettime(CLOCK_MONOTONIC' || true)
if [[ "$bare_count" -eq 0 ]]; then
    pass "no bare clock_gettime(CLOCK_MONOTONIC) in cmd_offset"
else
    fail "bare clock_gettime(CLOCK_MONOTONIC) still present in cmd_offset ($bare_count occurrences)"
fi

begin_test "ns-time.c: sys/syscall.h is included"
grep -q '#include <sys/syscall.h>' "$NS_TIME_SRC" \
    && pass "sys/syscall.h included" || fail "sys/syscall.h not included"

# ── x86_64 integration ────────────────────────────────────────────────────────
# Integration sections require the ns-time-gcc binary built by `make programs`.
# ci-branch runs programs before ci-test; ci-patch / nightly do not — so skip
# gracefully when the binary is absent instead of failing the tier.

begin_test "ns-time offset: binary exists (make programs required)"
if [[ -x "$NS_TIME_GCC" ]]; then
    pass "ns-time-gcc binary present"
else
    pass "ns-time-gcc absent — integration skipped (run: make programs for full coverage)"
fi

begin_test "ns-time offset: exit 0 and reports +100s offset on x86_64"
if [[ ! -x "$NS_TIME_GCC" ]]; then
    pass "skip — ns-time-gcc binary absent"
else
    out=$("$NS_TIME_GCC" offset 2>&1) && rc=0 || rc=$?
    if [[ $rc -eq 0 ]]; then
        if [[ "$out" == *"+100s offset applied ok"* ]]; then
            pass "ns-time offset: exit 0, '+100s offset applied ok' in output"
        else
            fail "ns-time offset: exit 0 but expected output not found (got: $out)"
        fi
    elif [[ "$out" == *"Operation not permitted"* ]] || \
         [[ "$out" == *"EPERM"* ]]; then
        # CLONE_NEWTIME requires CAP_SYS_ADMIN on some hosts; not a test failure.
        pass "ns-time offset: skip — CLONE_NEWTIME not permitted on this host (needs CAP_SYS_ADMIN)"
    else
        fail "ns-time offset: exited $rc, unexpected error: $out"
    fi
fi

begin_test "ns-time setns-mt: exit 0 on x86_64 (regression guard)"
if [[ ! -x "$NS_TIME_GCC" ]]; then
    pass "skip — ns-time-gcc binary absent"
else
    out=$("$NS_TIME_GCC" setns-mt 2>&1) && rc=0 || rc=$?
    if [[ $rc -eq 0 ]]; then
        pass "ns-time setns-mt: exit 0"
    elif [[ "$out" == *"Operation not permitted"* ]] || \
         [[ "$out" == *"EPERM"* ]] || \
         [[ "$out" == *"SKIP"* ]]; then
        pass "ns-time setns-mt: skip — not permitted or skipped on this host"
    else
        fail "ns-time setns-mt: exited $rc, unexpected error: $out"
    fi
fi

# ── shellcheck ────────────────────────────────────────────────────────────────

begin_test "shellcheck: test-ns-time-fix.sh"
shellcheck --severity=warning "$REPO/tests/ci/test-ns-time-fix.sh" \
    && pass "shellcheck clean" || fail "shellcheck errors"

finish
