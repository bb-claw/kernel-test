#!/bin/bash
# make hook-dev-test: the installed block really runs in pre-push, and removing it leaves no trace.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

tmpdir
work="$_LAST_TMPDIR"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
git init -q --initial-branch=dev "$work"
mkdir "$work/scripts"
cp -R "$REPO/.githooks" "$work/"
cp "$REPO/scripts/hook-dev-test.sh" "$work/scripts/"
# Stub scan: this test is not about secrets and needs no gitleaks.
printf '#!/bin/sh\nexit 0\n' > "$work/scripts/secret-scan.sh"; chmod +x "$work/scripts/secret-scan.sh"
cat > "$work/Makefile" <<'EOF'
hook-push:
	@exit $${LINT_RC:-0}
dev-test:
	@echo DEV-TEST-RAN; exit $${DEV_RC:-0}
EOF
cd "$work"
HOOK=.githooks/pre-push
# The committed hook must not have the block, but a developer's checkout may.
sed -i '/# dev-test-hook-begin/,/# dev-test-hook-end/d' "$HOOK"
cp "$HOOK" "$work/before"
git add -A
git -c user.name="CI Test" -c user.email=test@example.com commit -q -m "initial"
git update-ref refs/remotes/origin/dev HEAD
ref="refs/heads/dev $(git rev-parse HEAD) refs/heads/dev 0000000000000000000000000000000000000000"

# push VAR=… — runs the hook like git does; sets out and rc.
push() { rc=0; out=$(env "$@" bash "$HOOK" origin url <<< "$ref" 2>&1) || rc=$?; }

begin_test "not installed: pre-push does not run dev-test"
push DEV_RC=0
assert_eq "$rc" 0 "hook passes"
assert_not_contains "$out" "DEV-TEST-RAN" "dev-test did not run"

begin_test "installed: pre-push runs dev-test and obeys its result"
assert_exit0 "install" bash scripts/hook-dev-test.sh
assert_exit0 "hook is valid bash" bash -n "$HOOK"
push DEV_RC=0
assert_eq "$rc" 0 "hook passes when dev-test passes"
assert_contains "$out" "DEV-TEST-RAN" "dev-test ran"
push DEV_RC=1
assert_eq "$rc" 1 "hook blocks when dev-test fails"
assert_contains "$out" "FAIL: dev-test" "dev-test is named as the reason"

begin_test "installed: no dev-test after an earlier failure"
push LINT_RC=1
assert_eq "$rc" 1 "hook blocks"
assert_not_contains "$out" "DEV-TEST-RAN" "the slow dev-test is not started"

begin_test "running it again removes the block without a trace"
assert_exit0 "remove" bash scripts/hook-dev-test.sh
assert_exit0 "hook is unchanged" cmp "$HOOK" "$work/before"

begin_test "a hook without the Result section is refused, not broken"
sed -i '/^# ── Result/d' "$HOOK"
cp "$HOOK" "$work/no-anchor"
assert_exit1 "install fails" bash scripts/hook-dev-test.sh
assert_exit0 "hook is unchanged" cmp "$HOOK" "$work/no-anchor"

cd "$REPO"
finish
