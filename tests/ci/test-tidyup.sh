#!/bin/bash
# Acceptance test for KT-002 — make tidyup (cron-safe disk reclaim).
# Verifies: BusyBox binaries always preserved, stale regenerable dirs removed,
# fresh dirs kept, DRY_RUN deletes nothing, local cache/ left alone when not shared,
# and the Makefile wiring (target, variable, 30G ccache default).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

TIDYUP="$REPO/lib/tidyup.sh"

# Build a sandbox clone layout. $_LAST_TMPDIR is the fake repo root.
# Old entries are aged past the threshold; fresh entries stay recent.
make_sandbox() {
    tmpdir
    local d="$_LAST_TMPDIR"
    mkdir -p "$d/build/oldconfig-x86_64" "$d/build/freshconfig-x86_64" \
             "$d/cache/0" "$d/cache/lock" "$d/bisect/old-run" "$d/dmesg/old-cap" \
             "$d/valgrind" "$d/bug-hunt"
    echo obj > "$d/build/oldconfig-x86_64/vmlinux"
    echo obj > "$d/build/freshconfig-x86_64/vmlinux"
    echo ccache > "$d/cache/0/abc"
    printf '\x7fELF' > "$d/cache/busybox-x86_64"
    printf '\x7fELF' > "$d/cache/busybox-riscv64"
    echo sh > "$d/cache/busybox-x86_64.applets"
    echo log > "$d/bisect/old-run/log"
    echo cap > "$d/dmesg/old-cap/dmesg.txt"
    echo vg > "$d/valgrind/old-run.log"
    echo finding > "$d/bug-hunt/findings-old.md"
    # Age the "old" set to 20 days; busybox is deliberately aged too, to prove the
    # name-based exclusion wins over the age filter.
    touch -d '20 days ago' \
        "$d/build/oldconfig-x86_64" "$d/cache/0" "$d/cache/lock" \
        "$d/cache/busybox-x86_64" "$d/cache/busybox-riscv64" \
        "$d/cache/busybox-x86_64.applets" "$d/bisect/old-run" "$d/dmesg/old-cap" \
        "$d/valgrind/old-run.log" "$d/bug-hunt/findings-old.md"
    SANDBOX="$d"
}

run_tidyup() {   # extra env=val args forwarded to the script
    ( cd "$SANDBOX" && env TIDY_AGE_DAYS=14 BUILD_DIR=build CACHE_DIR=cache "$@" \
        "$TIDYUP" ) >/dev/null 2>&1
}

exists() { [[ -e "$SANDBOX/$1" ]]; }

# ── 1. Apply: stale removed, fresh + BusyBox preserved ────────────────────────
begin_test "tidyup removes stale regenerable dirs, keeps fresh + BusyBox"
make_sandbox
run_tidyup CCACHE_SHARED=1 DRY_RUN=0
exists cache/busybox-x86_64            && pass "busybox-x86_64 preserved (aged 20d)"           || fail "busybox-x86_64 deleted"
exists cache/busybox-riscv64          && pass "busybox-riscv64 preserved (aged 20d)"          || fail "busybox-riscv64 deleted"
exists cache/busybox-x86_64.applets  && pass "busybox command list preserved"               || fail "busybox command list deleted"
exists build/freshconfig-x86_64      && pass "fresh build dir preserved"                    || fail "fresh build dir deleted"
exists build/oldconfig-x86_64        && fail "stale build dir NOT removed"                  || pass "stale build dir removed"
exists cache/0                       && fail "stale ccache object NOT removed"              || pass "stale ccache object removed"
exists bisect/old-run                && fail "stale bisect dir NOT removed"                 || pass "stale bisect dir removed"
exists valgrind/old-run.log          && fail "stale valgrind log NOT removed"              || pass "stale valgrind log removed"
exists dmesg/old-cap                 && pass "dmesg capture preserved (not a tidyup root)"     || fail "dmesg capture deleted"
exists bug-hunt/findings-old.md      && pass "bug-hunt findings preserved (not a tidyup root)" || fail "bug-hunt findings deleted"

# ── 2. DRY_RUN deletes nothing ───────────────────────────────────────────────
begin_test "tidyup DRY_RUN=1 deletes nothing"
make_sandbox
run_tidyup CCACHE_SHARED=1 DRY_RUN=1
exists build/oldconfig-x86_64 && pass "DRY_RUN kept stale build dir"  || fail "DRY_RUN deleted a dir"
exists cache/0                && pass "DRY_RUN kept stale ccache obj"  || fail "DRY_RUN deleted ccache obj"

# ── 3. Local-only cache (no shared) is left untouched ────────────────────────
begin_test "tidyup leaves local cache/ alone when CCACHE_SHARED=0"
make_sandbox
run_tidyup CCACHE_SHARED=0 DRY_RUN=0
exists cache/0                && pass "local ccache object kept (active cache)" || fail "active local cache object removed"
exists cache/busybox-x86_64    && pass "busybox kept"                            || fail "busybox deleted"
exists build/oldconfig-x86_64 && fail "stale build dir NOT removed"            || pass "stale build dir still removed"

# ── 4. Makefile wiring ───────────────────────────────────────────────────────
begin_test "Makefile: tidyup target, TIDY_AGE_DAYS default, CCACHE_SHARED flag"
mk=$(cat "$REPO/Makefile")
assert_contains "$mk" "tidyup:"                "tidyup target present"
assert_contains "$mk" "TIDY_AGE_DAYS      ?= 14" "TIDY_AGE_DAYS defaults to 14"
assert_contains "$mk" "CCACHE_SHARED   := 1"     "CCACHE_SHARED=1 on shared branch"
assert_contains "$mk" "CCACHE_SHARED   := 0"     "CCACHE_SHARED=0 on fallback branch"
phony=$(grep '^.PHONY:' "$REPO/Makefile")
assert_contains "$phony" "tidyup" "tidyup declared .PHONY"

begin_test "Makefile: shared ccache cap lowered to 30G"
shared=$(grep '^SHARED_CCACHE_MAX_SIZE' "$REPO/Makefile")
assert_contains "$shared" "30G" "SHARED_CCACHE_MAX_SIZE ?= 30G"

finish
