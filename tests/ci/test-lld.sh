#!/bin/bash
# CI tests for LLD auto-detect: detect_lld() unit tests, preflight output.
# What build.sh and report.sh do with the linker: test-KT-015-riscv-cfi-lld.sh
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
. "$REPO/tests/ci/lib.sh"

# ── Helpers ───────────────────────────────────────────────────────────────────

make_base_dir() {
    local d
    d=$(mktemp -d)
    for t in df awk mkdir env printf dirname date bash sort head grep cut; do
        ln -sf "$(command -v "$t")" "$d/$t"
    done
    echo "$d"
}

add_lld_stub() {
    local bd="$1" ver="$2"
    printf '#!/bin/bash\necho "LLD %s (compatible with GNU linkers)"\n' "$ver" > "$bd/ld.lld"
    chmod +x "$bd/ld.lld"
}

add_min_version_stub() {
    local kdir="$1" ver="$2"
    printf '#!/bin/bash\necho "%s"\n' "$ver" > "$kdir/scripts/min-tool-version.sh"
    chmod +x "$kdir/scripts/min-tool-version.sh"
}

run_detect_lld() {
    # Run detect_lld() in a subshell with controlled PATH and KERNEL_TREE.
    # Prints "ok VER MIN" on success, "fail VER MIN" on failure.
    local bd="$1" kdir="${2:-}"
    (
        PATH="$bd"
        USE_LLD="${USE_LLD:-1}"
        # shellcheck disable=SC2034  # KERNEL_TREE is read by detect_lld() from sourced common.sh
        KERNEL_TREE="$kdir"
        . "$REPO/lib/common.sh"
        if detect_lld; then
            echo "ok $LLD_VERSION $LLD_MIN"
        else
            echo "fail $LLD_VERSION $LLD_MIN"
        fi
    )
}

# ── detect_lld() unit tests ───────────────────────────────────────────────────
begin_test "detect_lld: good LLD version"
bd=$(make_base_dir)
add_lld_stub "$bd" "22.1.8"
kdir=$(mktemp -d) && mkdir -p "$kdir/scripts"
add_min_version_stub "$kdir" "17.0.1"
result=$(run_detect_lld "$bd" "$kdir")
[[ "$result" == "ok 22.1.8 17.0.1" ]] \
    && pass "returns 0, sets LLD_VERSION=22.1.8 LLD_MIN=17.0.1" \
    || fail "expected 'ok 22.1.8 17.0.1', got '$result'"
rm -rf "$bd" "$kdir"

begin_test "detect_lld: LLD version too old"
bd=$(make_base_dir)
add_lld_stub "$bd" "14.0.6"
kdir=$(mktemp -d) && mkdir -p "$kdir/scripts"
add_min_version_stub "$kdir" "17.0.1"
result=$(run_detect_lld "$bd" "$kdir")
[[ "$result" == "fail 14.0.6 17.0.1" ]] \
    && pass "returns 1, sets LLD_VERSION=14.0.6 (below min)" \
    || fail "expected 'fail 14.0.6 17.0.1', got '$result'"
rm -rf "$bd" "$kdir"

begin_test "detect_lld: ld.lld absent"
bd=$(make_base_dir)
result=$(run_detect_lld "$bd" "")
[[ "$result" == "fail  17.0.1" ]] \
    && pass "returns 1, LLD_VERSION empty" \
    || fail "expected 'fail  17.0.1', got '$result'"
rm -rf "$bd"

begin_test "detect_lld: USE_LLD=0 disables"
bd=$(make_base_dir)
add_lld_stub "$bd" "22.1.8"
result=$(USE_LLD=0 run_detect_lld "$bd" "")
[[ "$result" == "fail  17.0.1" ]] \
    && pass "returns 1 immediately when USE_LLD=0" \
    || fail "expected 'fail  17.0.1', got '$result'"
rm -rf "$bd"

begin_test "detect_lld: reads min from kernel scripts/min-tool-version.sh"
bd=$(make_base_dir)
add_lld_stub "$bd" "19.0.0"
kdir=$(mktemp -d) && mkdir -p "$kdir/scripts"
add_min_version_stub "$kdir" "18.0.0"
result=$(run_detect_lld "$bd" "$kdir")
[[ "$result" == "ok 19.0.0 18.0.0" ]] \
    && pass "uses 18.0.0 from kernel min-tool-version.sh (not hardcoded 17.0.1)" \
    || fail "expected 'ok 19.0.0 18.0.0', got '$result'"
rm -rf "$bd" "$kdir"

begin_test "detect_lld: falls back to 17.0.1 without kernel tree"
bd=$(make_base_dir)
add_lld_stub "$bd" "22.1.8"
result=$(run_detect_lld "$bd" "")
[[ "$result" == "ok 22.1.8 17.0.1" ]] \
    && pass "uses hardcoded 17.0.1 fallback when KERNEL_TREE has no min-tool-version.sh" \
    || fail "expected 'ok 22.1.8 17.0.1', got '$result'"
rm -rf "$bd"

# ── preflight output ──────────────────────────────────────────────────────────
begin_test "preflight: prints LLD version when LLD available"
bd=$(make_base_dir)
add_lld_stub "$bd" "22.1.8"
kdir=$(mktemp -d) && mkdir -p "$kdir/scripts"
add_min_version_stub "$kdir" "17.0.1"
mkdir -p "$bd/../build" "$bd/../cache"
out=$(PATH="$bd" GCC=bash USE_LLD=1 KERNEL_TREE="$kdir" ARCHS=x86_64 \
    BUILD_DIR="$bd/../build" CACHE_DIR="$bd/../cache" \
    bash "$REPO/lib/preflight.sh" 2>&1 || true)
grep -q "LLD 22.1.8.*using ld.lld" <<< "$out" \
    && pass "output contains 'LLD 22.1.8 ... using ld.lld'" \
    || fail "expected LLD info in output, got: $out"
rm -rf "$bd" "$kdir"

begin_test "preflight: prints version mismatch when LLD too old"
bd=$(make_base_dir)
add_lld_stub "$bd" "14.0.6"
kdir=$(mktemp -d) && mkdir -p "$kdir/scripts"
add_min_version_stub "$kdir" "17.0.1"
mkdir -p "$bd/../build" "$bd/../cache"
out=$(PATH="$bd" GCC=bash USE_LLD=1 KERNEL_TREE="$kdir" ARCHS=x86_64 \
    BUILD_DIR="$bd/../build" CACHE_DIR="$bd/../cache" \
    bash "$REPO/lib/preflight.sh" 2>&1 || true)
grep -qE "14\.0\.6.*<.*17\.0\.1|below|BFD" <<< "$out" \
    && pass "output contains version mismatch warning" \
    || fail "expected version mismatch in output, got: $out"
rm -rf "$bd" "$kdir"

begin_test "preflight: prints 'not found' when LLD absent"
bd=$(make_base_dir)
mkdir -p "$bd/../build" "$bd/../cache"
out=$(PATH="$bd" GCC=bash USE_LLD=1 KERNEL_TREE="" ARCHS=x86_64 \
    BUILD_DIR="$bd/../build" CACHE_DIR="$bd/../cache" \
    bash "$REPO/lib/preflight.sh" 2>&1 || true)
grep -qE "not found|BFD" <<< "$out" \
    && pass "output contains 'not found — using BFD'" \
    || fail "expected 'not found' in output, got: $out"
rm -rf "$bd"

# ── llvm-objcopy detection (preflight output) ────────────────────────────────
begin_test "preflight: no objcopy warning when llvm-objcopy present"
bd=$(make_base_dir)
add_lld_stub "$bd" "22.1.8"
printf '#!/bin/bash\n' > "$bd/llvm-objcopy" && chmod +x "$bd/llvm-objcopy"
kdir=$(mktemp -d) && mkdir -p "$kdir/scripts"
add_min_version_stub "$kdir" "17.0.1"
mkdir -p "$bd/../build" "$bd/../cache"
out=$(PATH="$bd" GCC=bash USE_LLD=1 KERNEL_TREE="$kdir" ARCHS=x86_64 \
    BUILD_DIR="$bd/../build" CACHE_DIR="$bd/../cache" \
    bash "$REPO/lib/preflight.sh" 2>&1 || true)
grep -q "llvm-objcopy not found" <<< "$out" \
    && fail "unexpected objcopy warning in output: $out" \
    || pass "no objcopy warning when llvm-objcopy is present"
rm -rf "$bd" "$kdir"

begin_test "preflight: objcopy warning when llvm-objcopy absent"
bd=$(make_base_dir)
add_lld_stub "$bd" "22.1.8"
kdir=$(mktemp -d) && mkdir -p "$kdir/scripts"
add_min_version_stub "$kdir" "17.0.1"
mkdir -p "$bd/../build" "$bd/../cache"
out=$(PATH="$bd" GCC=bash USE_LLD=1 KERNEL_TREE="$kdir" ARCHS=x86_64 \
    BUILD_DIR="$bd/../build" CACHE_DIR="$bd/../cache" \
    bash "$REPO/lib/preflight.sh" 2>&1 || true)
grep -q "llvm-objcopy not found" <<< "$out" \
    && pass "objcopy warning printed when llvm-objcopy absent" \
    || fail "expected objcopy warning in output, got: $out"
rm -rf "$bd" "$kdir"

finish
