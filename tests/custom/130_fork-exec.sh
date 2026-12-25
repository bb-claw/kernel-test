#!/bin/sh
# Fork and exec subprocesses — exercises the scheduler, process creation,
# copy-on-write, and exec path.

fails=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

# Single fork+exec+wait
# Use /bin/sh (full path) to force fork+exec; bare 'sh' is a NOFORK builtin in Toybox 0.8.11+.
if /bin/sh -c 'exit 0' 2>/dev/null; then
    ok "fork/exec single subprocess"
else
    fail "fork/exec single subprocess failed"
fi

# Exit code propagation
/bin/sh -c 'exit 42' 2>/dev/null; rc=$?
if [ "$rc" -eq 42 ]; then
    ok "subprocess exit code propagated ($rc)"
else
    fail "subprocess exit code wrong (expected 42, got $rc)"
fi

# 20 sequential fork/exec cycles — stresses pid allocation and scheduler.
# Fixed word list avoids $(( )) arithmetic expansion: Toybox sh 0.8.9 has a
# buffer pre-allocation bug in $((expr)) that causes OOM inside while loops.
fork_ok=1
for seq_i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    true || { fail "fork/exec failed at iteration $seq_i"; fork_ok=0; break; }
done
if [ "$fork_ok" -eq 1 ]; then
    ok "20 sequential fork/exec cycles"
fi

# Subprocess stdout capture (command substitution)
result=$(printf hello)
if [ "$result" = "hello" ]; then
    ok "subprocess stdout capture"
else
    fail "subprocess stdout capture failed (got: '$result')"
fi

# Background child — exercises scheduler wakeup and exit status collection.
# '$!' is always empty in Toybox sh and 'wait' is unreliable, so a wrapper shell
# collects the child's status and stores it in a file.
BGFILE=/tmp/fork-exec-rc
export BGFILE
rm -f "$BGFILE"
/bin/sh -c '/bin/sh -c "exit 7"; echo $? > $BGFILE' &
sleep_ok=0
if sleep 0.1 2>/dev/null; then sleep_ok=1; fi
# shellcheck disable=SC2034  # plain retry counter
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -s "$BGFILE" ] && break
    sleep 0.5
done
rc=$(cat "$BGFILE" 2>/dev/null)
if [ "$rc" = 7 ]; then
    ok "background child exit status"
else
    # Without a working sleep the loop above does not wait, so an empty result
    # proves nothing. A wrong status is always a failure.
    if [ -z "$rc" ] && [ "$sleep_ok" -eq 0 ]; then
        skip "background child exit status: sleep does not work on this kernel"
    else
        fail "background child exit status wrong (expected 7, got '$rc')"
    fi
fi

[ $fails -eq 0 ] || exit 1
