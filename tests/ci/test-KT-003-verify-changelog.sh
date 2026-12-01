#!/bin/bash
# KT-003 — fleet-standard verify-changelog target (SH-063 adoption).
#
# CAPs: dev-cycle.verify-changelog
#
# scripts/verify-changelog.sh is a byte-identical copy of shepherd's
# canonical SH-063 script. This test exercises it directly plus the Makefile
# wiring (target, .PHONY, check-docs prerequisite) on both the real repo and
# throwaway sandboxes, mirroring tests/ci/test-SH-055-check-docs.sh and
# tests/ci/test-SH-056-verify-index-status.sh.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

# ── Scenario 1 — verify-changelog passes on current repo state ─────────────
begin_test "verify-changelog passes against current VERSION via Unreleased"
out=$(cd "$REPO" && sh scripts/verify-changelog.sh 2>&1) \
    || fail "verify-changelog exited non-zero on current repo (output: $out)"
assert_contains "$out" "ok" "verifier reports ok"
assert_contains "$out" "$(tr -d '[:space:]' < "$REPO/VERSION")" "verifier names the current VERSION"

# ── Scenario 2 — wired into check-docs / hook-push / ci-branch ──────────────
begin_test "check-docs, hook-push, ci-branch all invoke verify-changelog"
phony=$(awk '/^\.PHONY:/{flag=1} flag{printf "%s ", $0; if ($0 !~ /\\$/) {print ""; flag=0}}' "$REPO/Makefile")
assert_contains "$phony" "verify-changelog" ".PHONY includes verify-changelog"
out=$(make -C "$REPO" -n check-docs 2>&1)
assert_contains "$out" "verify-changelog.sh" "check-docs dry-run invokes verify-changelog.sh"
out=$(make -C "$REPO" -n hook-push 2>&1)
assert_contains "$out" "verify-changelog.sh" "hook-push expands PUSH_STEPS to include verify-changelog"
out=$(make -C "$REPO" -n ci-branch 2>&1)
assert_contains "$out" "verify-changelog.sh" "ci-branch prereqs include verify-changelog"

# ── Scenario 3 — fails when CHANGELOG.md is missing ─────────────────────────
begin_test "verify-changelog fails when CHANGELOG.md is missing"
tmpdir
work="$_LAST_TMPDIR"
cp "$REPO/scripts/verify-changelog.sh" "$work/verify-changelog.sh"
chmod +x "$work/verify-changelog.sh"
echo "0.1.0" > "$work/VERSION"
# NB: do NOT create CHANGELOG.md
out=$(cd "$work" && sh ./verify-changelog.sh 2>&1) \
    && fail "verify-changelog unexpectedly exited 0 with no CHANGELOG.md"
assert_contains "$out" "CHANGELOG.md missing" "verifier names the missing file"

# ── Scenario 4 — SKIP_CHANGELOG=1 bypasses the check ────────────────────────
begin_test "SKIP_CHANGELOG=1 bypasses verify-changelog"
out=$(cd "$work" && SKIP_CHANGELOG=1 sh ./verify-changelog.sh 2>&1) \
    || fail "verify-changelog should exit 0 under SKIP_CHANGELOG=1"
assert_contains "$out" "skipped" "verifier emits a skipped marker"

# ── Scenario 5 — fails when VERSION has neither a stamped heading nor ──────
# non-empty Unreleased content.
begin_test "verify-changelog fails on an undocumented VERSION"
cat > "$work/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

## [0.0.9]

### Added
- something old
EOF
out=$(cd "$work" && sh ./verify-changelog.sh 2>&1) \
    && fail "verify-changelog unexpectedly exited 0 with an undocumented VERSION"
assert_contains "$out" "no entry for VERSION" "verifier names the undocumented-version failure"

# ── Scenario 6 — passes once Unreleased carries real content ───────────────
begin_test "verify-changelog passes once Unreleased is non-empty"
cat > "$work/CHANGELOG.md" <<'EOF'
# Changelog

## [Unreleased]

### Added
- a real note

## [0.0.9]

### Added
- something old
EOF
out=$(cd "$work" && sh ./verify-changelog.sh 2>&1) \
    || fail "verify-changelog should pass once Unreleased is non-empty (output: $out)"
assert_contains "$out" "ok" "verifier reports ok with populated Unreleased"

finish
