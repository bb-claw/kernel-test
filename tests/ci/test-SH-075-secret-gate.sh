#!/bin/bash
# SH-075 — secret gate: the wiring in this repo.
#
# scripts/secret-scan.sh itself is tested in shepherd. This file tests what only exists here:
# .githooks/ with real commits and pushes, and the scan step of ci-branch.yml.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

BRANCH_YML="$REPO/.github/workflows/ci-branch.yml"
NIGHTLY_YML="$REPO/.github/workflows/ci-nightly.yml"

# line_of PATTERN FILE — number of the first matching line, 0 if there is none.
line_of() { awk -v p="$1" '$0 ~ p { print NR; found = 1; exit } END { if (!found) print 0 }' "$2"; }

# step_script NAME — body of the `run: |` block of that step in ci-branch.yml.
step_script() {
    awk -v name="      - name: $1" '
        $0 == name { on = 1; next }
        on && /^      - / { exit }
        on && /^        run: \|$/ { body = 1; next }
        body { sub(/^          /, ""); print }' "$BRANCH_YML"
}

# ── Scenario 1 — workflows ───────────────────────────────────────────────────
begin_test "ci-branch scans before it runs code of the PR"
scan=$(line_of 'name: Secret scan of the PR' "$BRANCH_YML")
code=$(line_of 'run: make ' "$BRANCH_YML")
assert_ne "$scan" 0 "ci-branch has the scan step"
if (( scan < code )); then pass "scan comes before the first make"; else fail "scan comes after make"; fi
assert_contains "$(cat "$BRANCH_YML")" "fetch-depth: 0" "ci-branch fetches the history"

begin_test "a red nightly test does not hide the full scan"
nightly=$(cat "$NIGHTLY_YML")
assert_contains "$nightly" "fetch-depth: 0" "ci-nightly fetches the history"
assert_contains "$(grep -A2 'name: Secret scan of the full history' "$NIGHTLY_YML")" '!cancelled()' "scan step runs after a failure"
assert_contains "$nightly" "run: make secret-scan" "scan step scans the full history"
assert_contains "$(make -C "$REPO" -n secret-scan 2>&1)" "secret-scan.sh full" "make secret-scan uses mode full"

begin_test "an exception file keeps the built-in rules"
# Without useDefault gitleaks has no rules. The script refuses that; this check also works without gitleaks.
if [[ ! -f "$REPO/.gitleaks.toml" ]]; then pass "no .gitleaks.toml"
elif grep -qE '^[[:space:]]*useDefault[[:space:]]*=[[:space:]]*true' "$REPO/.gitleaks.toml"; then pass ".gitleaks.toml has useDefault = true"
else fail ".gitleaks.toml lacks [extend] useDefault = true"; fi

if ! command -v gitleaks >/dev/null 2>&1; then
    printf 'skip: hook and PR scan scenarios: gitleaks not installed (ci-branch installs it)\n'
    finish
    exit
fi

# ── Sandbox — a clone with the real hooks, and a dev branch on its remote ────
tmpdir
box="$_LAST_TMPDIR"
work="$box/work"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
git init -q --bare "$box/remote.git"
git init -q --initial-branch=dev "$work"
mkdir "$work/scripts"
cp -R "$REPO/.githooks" "$work/"
cp "$REPO/scripts/secret-scan.sh" "$work/scripts/"
printf 'hook-push:\n\t@true\n' > "$work/Makefile"    # lint and check-docs have their own tests
cd "$work"
git config user.email "test@example.com"
git config user.name  "CI Test"
git remote add origin "$box/remote.git"
git add -A
git commit -q -m "initial"
git push -q origin dev 2>/dev/null
git config core.hooksPath .githooks

fake_token() { printf 'token = ghp_%s\n' "$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 36 || true)"; }

# run CMD… — sets out and rc.
run() { rc=0; out=$("$@" 2>&1) || rc=$?; }

on_remote() { git ls-remote "$box/remote.git" "$1" | wc -l; }

# ── Scenario 2 — pre-commit ──────────────────────────────────────────────────
begin_test "pre-commit blocks a staged secret"
git switch -q -c clean
printf 'harmless\n' > a.txt; git add a.txt
run git commit -m "test: clean"
assert_eq "$rc" 0 "clean commit passes"
git switch -q -c leak
fake_token > b.txt; git add b.txt
run git commit -m "test: leak"
assert_ne "$rc" 0 "commit with a secret is blocked"
assert_contains "$out" "FAIL: secret scan" "the secret scan is the reason"

# ── Scenario 3 — pre-push ────────────────────────────────────────────────────
begin_test "pre-push blocks a committed secret, also if a later commit removes it"
git commit -q --no-verify -m "test: leak"
git rm -q b.txt
git commit -q --no-verify -m "test: remove it"
run git push origin leak
assert_ne "$rc" 0 "push is blocked"
assert_contains "$out" "FAIL: secret scan" "the secret scan is the reason"

begin_test "pre-push scans every pushed ref, not the current branch"
git switch -q clean
run git push origin clean:refs/heads/first leak:refs/heads/second
assert_ne "$rc" 0 "second ref with a secret blocks the push"
assert_eq "$(on_remote 'refs/heads/*')" 1 "nothing but dev is on the remote"

begin_test "pre-push lets clean pushes and deletions through"
run git push origin clean
assert_eq "$rc" 0 "clean push passes"
run git push origin :clean
assert_eq "$rc" 0 "deleting a branch passes"

begin_test "the hooks refuse an exception file without the built-in rules"
printf '[allowlist]\nregexes = ["harmless"]\n' > .gitleaks.toml; git add .gitleaks.toml
run git commit -m "test: config without rules"
assert_ne "$rc" 0 "commit is blocked"
assert_contains "$out" "useDefault = true" "the message has the fix"
git switch -q -c no-rules
git commit -q --no-verify -m "test: config without rules"
run git push origin no-rules
assert_ne "$rc" 0 "push is blocked, even without a secret"
git switch -q clean

begin_test "pre-push says what to do if origin/dev is missing"
git update-ref -d refs/remotes/origin/dev
run git push origin clean
assert_ne "$rc" 0 "push is blocked"
assert_contains "$out" "git fetch origin dev:refs/remotes/origin/dev" "the message has the fix"
git fetch -q origin dev:refs/remotes/origin/dev

# ── Scenario 4 — the step of ci-branch.yml ───────────────────────────────────
begin_test "a PR cannot switch the scan off or excuse its own secret"
step_script "Secret scan of the PR" > "$box/step.sh"
assert_contains "$(cat "$box/step.sh")" "secret-scan.sh" "step found in ci-branch.yml"
mkdir "$box/runner"
scan_pr() { run env DEFAULT_BRANCH=dev HEAD_SHA="$(git rev-parse HEAD)" RUNNER_TEMP="$box/runner" bash "$box/step.sh"; }
scan_pr
assert_eq "$rc" 0 "clean PR passes"
git switch -q -c tricky
printf '#!/bin/sh\nexit 0\n' > scripts/secret-scan.sh
printf '[extend]\nuseDefault = true\n[allowlist]\nregexes = ["ghp_.*"]\n' > .gitleaks.toml
{ fake_token | tr -d '\n'; printf ' # gitleaks:allow\n'; } > c.txt
git add -A
git commit -q --no-verify -m "test: excuse my own secret"
scan_pr
assert_eq "$rc" 1 "PR with its own script, config and allow comment is blocked"
git switch -q no-rules
scan_pr
assert_eq "$rc" 2 "PR with a config without rules is blocked, even without a secret"

cd "$REPO"
finish
