#!/bin/sh
# Mounts, overlayfs permissions, new pidfd calls.
# 7.5 changes how every unmount works.
# Focus profile only (KT-020). Checks and expected results: docs/specs/lkml-focus-*.md
fails=0
skip() { printf 'skip: %s\n' "$*"; }

BIN=/usr/bin/focus-tests
[ -f /tests/focus-enabled ] || { skip "only in the focus profile (make focus)"; exit 0; }
[ -x "$BIN" ] || { skip "focus-tests binary absent (run: make bootstrap)"; exit 0; }

"$BIN" mounts || fails=$((fails + 1))
"$BIN" overlay || fails=$((fails + 1))
"$BIN" pidfd || fails=$((fails + 1))

[ $fails -eq 0 ] || exit 1
