#!/bin/sh
# perf counters attached to tasks that are exiting.
# A use-after-free shows up in 560_focus-kernel-log, needs KASAN and 2 CPUs.
# Focus profile only (KT-020). Checks and expected results: docs/specs/lkml-focus-*.md
fails=0
skip() { printf 'skip: %s\n' "$*"; }

BIN=/usr/bin/focus-tests
[ -f /tests/focus-enabled ] || { skip "only in the focus profile (make focus)"; exit 0; }
[ -x "$BIN" ] || { skip "focus-tests binary absent (run: make bootstrap)"; exit 0; }

"$BIN" perf || fails=$((fails + 1))

[ $fails -eq 0 ] || exit 1
