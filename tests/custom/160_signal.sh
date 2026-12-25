#!/bin/sh
# Signal delivery: kill syscall, process termination by signal, signal tracking.
# Exercises kernel do_send_sig and per-thread signal state.
# Toybox sh limitations that shape this test:
#   - '$!' is always empty (0.8.14), so the target writes its own PID to a file
#   - 'wait PID' is unreliable: it can return 0 for a signalled child, or hang.
#     A wrapper shell runs the target in the foreground and records its exit
#     status (128 + signal number) in a file instead.
#   - 'trap' is not a builtin; the builtin 'kill' only handles signal 0
#     reliably, so real signals use /bin/kill
# The target sleeps rather than spinning: a ':' busyloop in Toybox sh leaks
# memory until the guest is out of RAM.

fails=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

PIDFILE=/tmp/sig-pid
RCFILE=/tmp/sig-rc
TARGET=/tmp/sig-target.sh
export PIDFILE RCFILE TARGET

# kill -0: signal 0 tests process existence without sending a signal.
if kill -0 $$ 2>/dev/null; then
    ok "kill -0 self (process existence check)"
else
    fail "kill -0 self failed"
fi

# Target process: publish the PID, then sleep until a signal arrives.
# shellcheck disable=SC2016  # expanded by the target shell
printf '%s\n' 'echo $$ > $PIDFILE' 'exec sleep 60' > "$TARGET"

# Wait up to ~10 s for a file to become non-empty.
wait_file() {
    # shellcheck disable=SC2034  # plain retry counter
    for wf_i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        [ -s "$1" ] && return 0
        sleep 0.5
    done
    [ -s "$1" ]
}

# signal_test NAME EXPECTED_STATUS: send SIG<NAME> to a sleeping process and
# check that it died from exactly that signal.
signal_test() {
    rm -f "$PIDFILE" "$RCFILE"
    /bin/sh -c '/bin/sh $TARGET; echo $? > $RCFILE' 2>/dev/null &

    # Positive conditions only: Toybox sh ignores '!' in front of a function.
    if wait_file "$PIDFILE"; then :; else
        fail "SIG$1: target process did not start"
        return
    fi
    target=$(cat "$PIDFILE")

    if /bin/kill "-$1" "$target"; then :; else
        fail "SIG$1: kill could not signal pid $target"
        return
    fi

    if wait_file "$RCFILE"; then :; else
        fail "SIG$1: pid $target still running after the signal"
        /bin/kill -KILL "$target" 2>/dev/null
        return
    fi
    status=$(cat "$RCFILE")
    if [ "$status" -eq "$2" ]; then
        ok "SIG$1 terminates background process (status $status)"
    else
        fail "SIG$1: target exited with status $status, expected $2"
    fi
}

# The target and the polling loop both need a working sleep.
if sleep 0.1; then
    signal_test TERM 143
    signal_test KILL 137
    signal_test USR1 138
else
    skip "SIGTERM/SIGKILL/SIGUSR1: sleep does not work on this kernel"
fi

# /proc/self/status signal mask fields — kernel tracks per-thread signal state
for field in SigBlk SigIgn SigCgt; do
    if grep -q "^${field}:" /proc/self/status 2>/dev/null; then
        ok "/proc/self/status: $field present"
    else
        skip "/proc/self/status: $field not available"
    fi
done

[ $fails -eq 0 ] || exit 1
