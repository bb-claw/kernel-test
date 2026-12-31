#!/bin/sh
# Kernel log after all tests: memory errors (KASAN), lock checker reports, bugs, warnings.
# 030_check-dmesg runs too early to see what 510_ to 550_ cause.
# Focus profile only (KT-020).
fails=0
ok()   { printf 'ok: kernel-log: %s\n' "$*"; }
fail() { printf 'FAIL: kernel-log: %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

[ -f /tests/focus-enabled ] || { skip "only in the focus profile (make focus)"; exit 0; }

KLOG=/tmp/dmesg-focus.txt
dmesg > "$KLOG" 2>/dev/null
[ -s "$KLOG" ] || { fail "dmesg is empty"; exit 1; }

# "WARNING: file.c:123 at" and "WARNING: CPU:" are code warnings, "WARNING: possible ..." and
# so on come from the lock checker. The CPU bug lines ("Spectre V2 : WARNING: ...") are not matched.
REPORTS='(^|[] ])(BUG: |WARNING: ([^ ]+:[0-9]+ at|CPU: |possible |suspicious |inconsistent |bad unlock|held lock|lock held|Nested lock))|Oops(:| \[#)|refcount_t:'
count=$(grep -cE "$REPORTS" "$KLOG")
if [ "$count" -gt 0 ]; then
    fail "${count} report(s): $(grep -E "$REPORTS" "$KLOG" | head -1)"
    n=$(grep -nE "$REPORTS" "$KLOG" | head -1 | cut -d: -f1)
    tail -n +"$n" "$KLOG" | head -40
else
    ok "no memory, lock or bug report"
fi

[ $fails -eq 0 ] || exit 1
