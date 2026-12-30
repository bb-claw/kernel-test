#!/bin/sh
# io_uring results: receive one record, multishot limit, waitid on a pidfd.
# Each check has one right answer, the same as the matching system call.
# Focus profile only (KT-020). Checks and expected results: docs/specs/lkml-focus-*.md
fails=0
skip() { printf 'skip: %s\n' "$*"; }

BIN=/usr/bin/focus-tests
[ -f /tests/focus-enabled ] || { skip "only in the focus profile (make focus)"; exit 0; }
[ -x "$BIN" ] || { skip "focus-tests binary absent (run: make bootstrap)"; exit 0; }

"$BIN" io_uring || fails=$((fails + 1))

[ $fails -eq 0 ] || exit 1
