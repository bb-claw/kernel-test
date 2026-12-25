#!/bin/sh
# Scan the kernel ring buffer for serious errors and collect statistics.
# WARNINGs are reported but do not cause test failure — only BUG/Oops do.

fails=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'skip: %s\n' "$*"; }
info() { printf 'info: %s\n' "$*"; }

# Work on a file: the log can be large, and the size check also covers a
# missing dmesg command.
KLOG=/tmp/dmesg-klog.txt
dmesg > "$KLOG" 2>/dev/null
if [ ! -s "$KLOG" ]; then
    skip "dmesg produced no output"
    exit 0
fi

# BUG: — kernel assertion failure, always a hard failure. It must be a word of
# its own: "DEBUG:" is no bug. "ODEBUG:" lines are errors of the object debugging
# code, except the one that reports a passed selftest (KT-017).
bug_lines() { grep -E '(^|[^A-Za-z0-9_])BUG:|ODEBUG:' "$KLOG" | grep -v 'ODEBUG: selftest passed'; }
first=$(bug_lines | head -1)
if [ -n "$first" ]; then
    count=$(bug_lines | wc -l)
    fail "kernel BUG (${count}x): $first"
else
    ok "no kernel BUG"
fi

# Oops — kernel fault. x86 prints "Oops: 0002", arm64 "Internal error: Oops:",
# riscv "Oops [#1]".
if grep -qE 'Oops(:| \[#)' "$KLOG"; then
    first=$(grep -E 'Oops(:| \[#)' "$KLOG" | head -1)
    count=$(grep -cE 'Oops(:| \[#)' "$KLOG")
    fail "kernel Oops (${count}x): $first"
else
    ok "no kernel Oops"
fi

# WARNING: — report count, do not fail
if grep -q "WARNING:" "$KLOG"; then
    count=$(grep -c "WARNING:" "$KLOG")
    info "${count} WARNING(s) in dmesg"
    grep "WARNING:" "$KLOG" | head -5
else
    ok "no kernel WARNINGs"
fi

# Call trace — present after BUG/Oops/WARN, informational
if grep -qi "Call Trace:" "$KLOG"; then
    count=$(grep -ci "Call Trace:" "$KLOG")
    info "${count} Call Trace(s) in dmesg"
fi

# Kernel version line — first line of the log. It is gone when a small ring
# buffer has wrapped, which is not a kernel failure.
if grep -q "Linux version" "$KLOG"; then
    kver=$(grep "Linux version" "$KLOG" | head -1 | sed 's/.*Linux version //' | cut -d' ' -f1)
    ok "kernel version: $kver"
else
    skip "kernel version line not in dmesg (ring buffer wrapped)"
fi

[ $fails -eq 0 ] || exit 1
