#!/bin/sh
# Verify a clocksource was registered at boot.
# Catches regressions in the timer subsystem init path.
fails=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

CS_SYSFS=/sys/devices/system/clocksource/clocksource0/current_clocksource
KLOG=/tmp/clocksource-klog.txt
PATTERN='Switched to clocksource|clocksource.*registered|registered.*clocksource|using clocksource'

if [ -s "$CS_SYSFS" ]; then
    ok "clocksource active: $(cat "$CS_SYSFS")"
    exit 0
fi

# No sysfs: fall back to the kernel log.
dmesg > "$KLOG" 2>/dev/null
if [ ! -s "$KLOG" ]; then
    skip "no clocksource in sysfs and dmesg produced no output"
    exit 0
fi

if grep -qiE "$PATTERN" "$KLOG"; then
    cs=$(grep -iE "$PATTERN" "$KLOG" | tail -1)
    ok "clocksource active: $cs"
else
    if grep -q "Linux version" "$KLOG"; then
        fail "no active clocksource found in dmesg"
    else
        skip "clocksource messages not in dmesg (ring buffer wrapped)"
    fi
fi

[ $fails -eq 0 ] || exit 1
