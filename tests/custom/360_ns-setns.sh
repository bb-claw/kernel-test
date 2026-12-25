#!/bin/sh
# setns path: enter a namespace via fd — different kernel code path from unshare(2).
fails=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

[ -f /tests/ns-enabled ] || { skip "ns not enabled for this config (no /tests/ns-enabled)"; exit 0; }
[ -e /proc/self/ns/uts ] || { skip "CONFIG_NAMESPACES=n (no /proc/self/ns/uts)"; exit 0; }

NS_UTS=/usr/bin/ns-uts

if [ ! -x "$NS_UTS" ]; then
    skip "setns: ns-uts binary not found (make bootstrap)"
    exit 0
fi

# ── self-setns: setns into own current namespace via fd ───────────────────

if $NS_UTS setns /proc/self/ns/uts > /dev/null 2>&1; then
    ok "setns: self-setns on /proc/self/ns/uts succeeded"
else
    fail "setns: self-setns on /proc/self/ns/uts failed"
fi

# ── cross-setns: enter a foreign UTS namespace via fd ─────────────────────

# The background process has to outlive the check, which needs a working sleep.
# Toybox i386 has none with CONFIG_COMPAT_32BIT_TIME=n.
if sleep 0.1 2>/dev/null; then
    # Start a persistent process in a new UTS namespace. It writes its own PID once
    # it is inside the namespace: '$!' is always empty in Toybox sh.
    BGFILE=/tmp/ns-setns-pid
    export BGFILE
    rm -f "$BGFILE"
    # shellcheck disable=SC2016  # expanded by the child shell
    unshare -u /bin/sh -c 'echo $$ > $BGFILE; exec sleep 30' &
    # shellcheck disable=SC2034  # plain retry counter
    for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        [ -s "$BGFILE" ] && break
        sleep 0.5
    done
    bg=$(cat "$BGFILE" 2>/dev/null)

    if [ -n "$bg" ] && [ -e "/proc/$bg/ns/uts" ]; then
        self_inode=$(readlink /proc/self/ns/uts 2>/dev/null)
        target_inode=$(readlink "/proc/$bg/ns/uts" 2>/dev/null)
        if [ -n "$target_inode" ] && [ "$target_inode" != "$self_inode" ]; then
            if $NS_UTS setns "/proc/$bg/ns/uts" > /dev/null 2>&1; then
                ok "setns: entered foreign UTS namespace via ns-uts setns"
            else
                fail "setns: ns-uts setns into foreign UTS namespace failed"
            fi
        else
            fail "setns: child UTS namespace is not a new one (child '$target_inode', parent '$self_inode')"
        fi
    else
        fail "setns: background process in new UTS namespace not found (pid '$bg')"
    fi
    [ -z "$bg" ] || /bin/kill -KILL "$bg" 2>/dev/null
else
    skip "setns: foreign UTS namespace not tested, sleep does not work on this kernel"
fi

# ── net namespace setns: exercises a separate setns(2) code path ──────────

[ -e /proc/self/ns/net ] || { [ $fails -eq 0 ] || exit 1; exit 0; }

NS_NET=/usr/bin/ns-net

if [ -x "$NS_NET" ]; then
    if $NS_NET clone > /dev/null 2>&1; then
        ok "setns: ns-net clone (net namespace setns path exercised)"
    else
        fail "setns: ns-net clone failed"
    fi
else
    skip "setns: ns-net binary not found (make bootstrap)"
fi

[ $fails -eq 0 ] || exit 1
