#!/bin/bash
# KT-017 — the log checks tell a real kernel bug from words that only end in "BUG:".
#
# CAPs: cap.vm-tests.log-bug-detection
#
# Feeds made-up kernel logs to the real 030_check-dmesg.sh (fake dmesg command), to the real
# snapshot.c (fake klogctl) and to make dmesg's script (fake sudo).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
tmpdir; T="$_LAST_TMPDIR"
mkdir -p "$T/bin"
export LOG="$T/log"
# shellcheck disable=SC2016  # expanded when the stubs run
{
    printf '#!/bin/sh\ncat "$LOG"\n' > "$T/bin/dmesg"
    printf '#!/bin/sh\nexec "$@"\n' > "$T/bin/sudo"
}
chmod +x "$T/bin/"*

cat > "$T/klog.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
int fake_klogctl(int type, char *buf, int len);
int fake_klogctl(int type, char *buf, int len)
{
	FILE *f;
	size_t n;
	if (type == 10)
		return 65536;
	f = fopen(getenv("LOG"), "r");
	if (!f)
		return -1;
	n = fread(buf, 1, (size_t)len, f);
	fclose(f);
	return (int)n;
}
C
gcc -D_GNU_SOURCE -Dklogctl=fake_klogctl -o "$T/snapshot" \
    "$REPO/tests/programs/snapshot/snapshot.c" "$T/klog.c"

HARMLESS=("ODEBUG: selftest passed" "K1212_DEBUG: OpenCard" "DEBUG: fh len 4")
REAL=("BUG: kernel NULL pointer dereference, address: 0000000000000000"
      "watchdog: BUG: soft lockup - CPU#0 stuck for 26s!"
      "ODEBUG: free active (active state 0) object: 00000000 object type: timer_list"
      "ODEBUG: selftest fixups failed 1 != 0"
      "DEBUG: x BUG: sleeping function called from invalid context")

# check LINE → $rc030 $out030 $snap (bugs + lockups) $issue (ISSUE_LINE rows)
check() {
    printf '[    0.000000] Linux version 7.3.11\n[    0.100000] %s\n' "$1" > "$LOG"
    rc030=0; out030=$(PATH="$T/bin:$PATH" sh "$REPO/tests/custom/030_check-dmesg.sh") || rc030=$?
    sed 's/^/<6>/' "$LOG" > "$LOG.6"
    local s; s=$(LOG="$LOG.6" "$T/snapshot" || true)
    snap=$(sed -n 's/.*DMESG: .*bugs=\([0-9]*\).*lockup=\([0-9]*\).*/\1 \2/p' <<< "$s" | awk '{print $1 + $2}')
    issue=$(grep -c 'ISSUE_LINE:' <<< "$s" || true)
}

begin_test "harmless lines pass"
for l in "${HARMLESS[@]}"; do
    check "$l"
    assert_eq "$rc030" 0 "030_check-dmesg passes: $l"
    assert_contains "$out030" "ok: no kernel BUG" "030_check-dmesg says so: $l"
    assert_eq "$snap/$issue" 0/0 "snapshot counts nothing: $l"
done

begin_test "real bugs fail"
for l in "${REAL[@]}"; do
    check "$l"
    assert_eq "$rc030" 1 "030_check-dmesg fails: $l"
    assert_contains "$out030" "FAIL: kernel BUG (1x): [    0.100000] $l" "030_check-dmesg shows it: $l"
    assert_eq "$snap/$issue" 1/1 "snapshot counts it: $l"
done

begin_test "a real bug beside a passed selftest is found"
check "ODEBUG: selftest passed"
printf '[    0.2] BUG: unable to handle page fault\n' >> "$LOG"
out=$(PATH="$T/bin:$PATH" sh "$REPO/tests/custom/030_check-dmesg.sh" || true)
assert_contains "$out" "FAIL: kernel BUG (1x): [    0.2] BUG: unable" "only the real one is counted"

begin_test "make dmesg uses the same rule"
critical() { grep -A3 '^CRITICAL:' <<< "$out" || true; }
host() {
    printf '[    0.100000] %s\n' "$1" > "$LOG"
    rm -rf "$T/host"; mkdir -p "$T/host"
    PATH="$T/bin:$PATH" DATA_REPO="$T/host" SNAPSHOT=0 bash "$REPO/lib/dmesg.sh" > /dev/null 2>&1 || true
    out=$(cat "$T/host/dmesg/"*-analysis.txt)
}
host "ODEBUG: selftest passed"
assert_contains "$out" "Errors & Warnings" "the analysis ran"
assert_eq "$(critical)" "" "a passed selftest is not critical"
host "ODEBUG: free active (active state 0)"
assert_contains "$(critical)" "ODEBUG: free active" "an ODEBUG error is critical"
host "BUG: sleeping function called from invalid context"
assert_contains "$(critical)" "BUG: sleeping" "a real bug is critical"

finish
