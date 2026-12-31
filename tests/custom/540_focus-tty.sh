#!/bin/sh
# tty flow control: output must run after the last TCOON.
# Race between two threads, needs 2 CPUs.
# Focus profile only (KT-020). Checks and expected results: docs/specs/lkml-focus-*.md
fails=0
skip() { printf 'skip: %s\n' "$*"; }

BIN=/usr/bin/focus-tests
[ -f /tests/focus-enabled ] || { skip "only in the focus profile (make focus)"; exit 0; }
[ -x "$BIN" ] || { skip "focus-tests binary absent (run: make bootstrap)"; exit 0; }

mkdir -p /dev/pts
mount -t devpts none /dev/pts 2>/dev/null
"$BIN" tty || fails=$((fails + 1))

[ $fails -eq 0 ] || exit 1
