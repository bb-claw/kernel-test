#!/bin/bash
# CI tests for shared ccache auto-detect and ccache-init.
# Covers coverage-map paths: K1 (shared dir present → shared path),
# K2 (shared dir absent → local fallback), K3 (ccache-init idempotent),
# K4 (ccache.conf after init has expected keys).
# Does not require a kernel build or ccache already configured.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

# ── Prerequisite: ccache binary ──────────────────────────────────────────────
# make ccache-status / ccache-init shell out to `ccache`; without it they fail.
# Mirrors the skip pattern used by test-build-sentinel.sh.
if ! command -v ccache &>/dev/null; then
    printf 'skip  test-ccache-share.sh: ccache not installed\n'
    exit 0
fi

# ── K1: shared dir present → CCACHE_DIR resolves to shared path ─────────────

begin_test "ccache-auto-detect-shared"
tmpdir
_shared="$_LAST_TMPDIR/kernel-test-ccache"
mkdir -p "$_shared"
_out=$(make -s -C "$REPO" ccache-status SHARED_CCACHE_DIR="$_shared" 2>/dev/null)
assert_contains "$_out" "CCACHE_DIR=$_shared" "K1: shared dir used when present"

# ── K2: shared dir absent → CCACHE_DIR falls back to local cache/ ───────────

begin_test "ccache-auto-detect-local"
tmpdir
_absent="$_LAST_TMPDIR/no-such-dir"
_out=$(make -s -C "$REPO" ccache-status SHARED_CCACHE_DIR="$_absent" 2>/dev/null)
assert_contains "$_out" "CCACHE_DIR=$REPO/cache" "K2: falls back to local cache/"

# ── K3: ccache-init is idempotent ────────────────────────────────────────────

begin_test "ccache-init-idempotent"
tmpdir
_shared="$_LAST_TMPDIR/shared-cache"
# First run
make -s -C "$REPO" ccache-init SHARED_CCACHE_DIR="$_shared" 2>/dev/null
_conf1=""
[[ -f "$_shared/ccache.conf" ]] && _conf1=$(cat "$_shared/ccache.conf")
# Second run
make -s -C "$REPO" ccache-init SHARED_CCACHE_DIR="$_shared" 2>/dev/null
_conf2=""
[[ -f "$_shared/ccache.conf" ]] && _conf2=$(cat "$_shared/ccache.conf")
assert_eq "$_conf1" "$_conf2" "K3: ccache.conf unchanged on second ccache-init"

# ── K4: ccache.conf after init contains expected keys ───────────────────────

begin_test "ccache-init-config-keys"
tmpdir
_shared="$_LAST_TMPDIR/shared-cache2"
make -s -C "$REPO" ccache-init SHARED_CCACHE_DIR="$_shared" 2>/dev/null
_conf=""
[[ -f "$_shared/ccache.conf" ]] && _conf=$(cat "$_shared/ccache.conf")
assert_contains "$_conf" "max_size = 30G"      "K4: max_size=30G in ccache.conf"
assert_contains "$_conf" "sloppiness = time_macros" "K4: sloppiness=time_macros in ccache.conf"
assert_contains "$_conf" "compression_level = 1" "K4: compression_level=1 in ccache.conf"
# base_dir is per build (CCACHE_BASEDIR in lib/build.sh); a fixed value here would mislead.
assert_not_contains "$_conf" "base_dir" "K4: base_dir not written"

begin_test "ccache-init-rerun-keeps-objects"
echo object > "$_shared/keep-me"
make -s -C "$REPO" ccache-init SHARED_CCACHE_DIR="$_shared" 2>/dev/null
assert_eq "$(cat "$_shared/keep-me" 2>/dev/null)" "object" "K4: re-run deletes nothing"

finish
