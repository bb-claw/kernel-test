#!/bin/bash
# KT-004 — hardened ci-release promote (main ruleset bypass).
#
# CAPs: dev-cycle.ci-release-promote
#
# The promote step pushes main directly; main's branch ruleset can reject that
# push when the promote actor lacks a bypass. The one-time fix is a GitHub
# ruleset edit (not testable here), but the recipe must fail *loudly* and
# *cleanly* on rejection. This test exercises scripts/ci-release-promote.sh
# against local bare remotes — one that accepts main pushes (happy path) and
# one whose pre-receive hook rejects them like a ruleset would.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

PROMOTE="$REPO/scripts/ci-release-promote.sh"

# Build a sandbox: work repo on `dev`, origin = bare remote, main one commit
# behind dev. If reject=1, install a pre-receive hook that declines main.
# Sets globals WORK and REMOTE (both under a tracked tmpdir).
make_sandbox() {
    local reject="${1:-0}"
    tmpdir; REMOTE="$_LAST_TMPDIR/origin.git"
    git init -q --bare "$REMOTE"

    tmpdir; WORK="$_LAST_TMPDIR"
    git -C "$WORK" init -q -b main
    git -C "$WORK" config user.email "test@example.com"
    git -C "$WORK" config user.name  "CI Test"
    echo "0.2.0" > "$WORK/VERSION"
    git -C "$WORK" add VERSION
    git -C "$WORK" commit -q -m "seed main"
    git -C "$WORK" remote add origin "$REMOTE"
    git -C "$WORK" push -q origin main
    git -C "$WORK" checkout -q -b dev
    echo "KT-004 change" > "$WORK/change.txt"
    git -C "$WORK" add change.txt
    git -C "$WORK" commit -q -m "dev work"
    git -C "$WORK" push -q origin dev
    git -C "$WORK" fetch -q origin   # populate origin/main, origin/dev tracking refs
    git -C "$WORK" checkout -q dev

    # Install the ruleset-mimicking reject hook only AFTER seeding, so it
    # declines the promote's main push but not the sandbox setup.
    if [[ "$reject" == "1" ]]; then
        cat > "$REMOTE/hooks/pre-receive" <<'HOOK'
#!/bin/sh
while read -r old new ref; do
    if [ "$ref" = "refs/heads/main" ]; then
        echo "remote: - Required status check \"lint → programs → ci-test\" is expected." >&2
        echo "remote: (push declined due to repository rule violations)" >&2
        exit 1
    fi
done
exit 0
HOOK
        chmod +x "$REMOTE/hooks/pre-receive"
    fi
}

run_promote() { ( cd "$WORK" && REMOTE=origin sh "$PROMOTE" 2>&1 ); }

# ── Scenario: Makefile wiring ──────────────────────────────────────────────
begin_test "ci-release-promote is wired to the script and ci-release"
phony=$(awk '/^\.PHONY:/{flag=1} flag{printf "%s ", $0; if ($0 !~ /\\$/) {print ""; flag=0}}' "$REPO/Makefile")
assert_contains "$phony" "ci-release-promote" ".PHONY includes ci-release-promote"
out=$(make -C "$REPO" -n ci-release-promote 2>&1)
assert_contains "$out" "ci-release-promote.sh" "ci-release-promote dry-run invokes the script"
out=$(make -C "$REPO" -n ci-release 2>&1)
assert_contains "$out" "ci-release-promote.sh" "ci-release reaches ci-release-promote"
assert_file_exists "$PROMOTE" "promote script exists"
[[ -x "$PROMOTE" ]] && pass "promote script is executable" || fail "promote script not executable"

# ── Scenario: guard — must run on dev ──────────────────────────────────────
begin_test "promote refuses to run off dev"
make_sandbox 0
git -C "$WORK" checkout -q main
out=$( ( cd "$WORK" && REMOTE=origin sh "$PROMOTE" 2>&1 ) && fail "promote should refuse off dev" || true )
assert_contains "$out" "must run on 'dev'" "names the branch guard"

# ── Scenario: guard — tag already exists ───────────────────────────────────
begin_test "promote refuses when the tag already exists"
make_sandbox 0
git -C "$WORK" tag v0.2.0
out=$(run_promote && fail "promote should refuse a duplicate tag" || true)
assert_contains "$out" "already exists" "names the duplicate-tag guard"
assert_eq "$(git -C "$WORK" branch --show-current)" "dev" "still on dev after the guard"

# ── Scenario: ci-release promotes end-to-end on a fresh version ─────────────
begin_test "promote fast-forwards main and pushes the tag"
make_sandbox 0
dev_head=$(git -C "$WORK" rev-parse dev)
out=$(run_promote) || fail "promote should succeed against an accepting remote (output: $out)"
assert_contains "$out" "promoted dev → main" "reports success"
assert_eq "$(git --git-dir="$REMOTE" rev-parse refs/heads/main)" "$dev_head" "remote main fast-forwarded to dev"
assert_eq "$(git --git-dir="$REMOTE" rev-parse 'refs/tags/v0.2.0^{commit}')" "$dev_head" "remote tag v0.2.0 points at the promoted commit"
assert_eq "$(git -C "$WORK" branch --show-current)" "dev" "restored to dev after success"

# ── Scenario: promote failure is diagnosed, not silently stranded ──────────
begin_test "a ruleset-rejected main push is diagnosed and leaves no dangling tag"
make_sandbox 1
main_before=$(git --git-dir="$REMOTE" rev-parse refs/heads/main)
out=$(run_promote && fail "promote should fail when the remote rejects main" || true)
assert_contains "$out" "rejected the direct push to main" "diagnoses the rejection"
assert_contains "$out" "patch" "names the push-produced check remedy (the real fix)"
assert_contains "$out" "bypass" "also mentions the bypass alternative"
assert_contains "$out" "KT-004" "points at the story for details"
assert_eq "$(git -C "$WORK" branch --show-current)" "dev" "restored to dev after rejection"
assert_eq "$(git -C "$WORK" tag -l v0.2.0)" "" "no dangling local tag blocks the next retry"
assert_eq "$(git --git-dir="$REMOTE" rev-parse refs/heads/main)" "$main_before" "remote main unchanged after rejection"

finish
