#!/bin/bash
# KT-008 — Claude Code launch context: core memory at launch, the rest on demand.
#
# CAPs: cap.dev-cycle.claude-context
#
# scripts/lint-claude-context.sh guards the layout: imports, launch budget,
# the "Read on demand" table, and path-scoped .claude/rules. Each scenario
# builds a minimal fixture repo with one defect and expects that check to fail;
# the real repo must pass, and .gitignore must track .claude/rules/ only.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

LINT="$REPO/scripts/lint-claude-context.sh"

# fixture — a valid minimal layout in $FX: one import, one on-demand file, one rule.
fixture() {
    tmpdir; FX="$_LAST_TMPDIR"
    mkdir -p "$FX/memory" "$FX/.claude/rules" "$FX/lib"
    printf 'core\n'   > "$FX/memory/project.md"
    printf 'detail\n' > "$FX/memory/code-quality.md"
    printf '# index\n' > "$FX/memory/MEMORY.md"
    printf '# readme\n' > "$FX/memory/README.md"
    printf '#!/bin/bash\n' > "$FX/lib/build.sh"
    cat > "$FX/CLAUDE.md" <<'EOF'
# CLAUDE.md
@memory/project.md

### Read on demand

| Read | Before you |
|---|---|
| `memory/code-quality.md` | edit a script |
EOF
    cat > "$FX/.claude/rules/bash.md" <<'EOF'
---
paths:
  - "lib/**/*.sh"
---

Read `memory/code-quality.md` first.
EOF
}

lint() { REPO_ROOT="$FX" "$@" "$LINT" 2>&1; }
expect_fail() {  # expect_fail DESC NEEDLE [ENV...]
    local desc="$1" needle="$2"; shift 2
    local out rc=0
    out=$(REPO_ROOT="$FX" env "$@" "$LINT" 2>&1) || rc=$?
    assert_eq "$rc" "1" "$desc: exits 1"
    assert_contains "$out" "$needle" "$desc: names the problem"
}

# ── Scenario: the layout passes ──────────────────────────────────────────────

begin_test "valid layout passes"
fixture
out=$(lint env) && rc=0 || rc=$?
assert_eq "$rc" "0" "fixture passes"
assert_contains "$out" "launch context 1 KB / 48 KB" "budget reported"

begin_test "the real repo passes"
assert_exit0 "lint-claude-context on the repo" "$LINT"

# ── Scenario: imports ────────────────────────────────────────────────────────

begin_test "W1: absolute @import is rejected"
fixture
printf '@/home/someone/.claude/RTK.md\n' >> "$FX/CLAUDE.md"
expect_fail "absolute import" "from outside the repo"

begin_test "W1: missing @import is rejected"
fixture
printf '@memory/gone.md\n' >> "$FX/CLAUDE.md"
expect_fail "missing import" "memory/gone.md, which does not exist"

begin_test "W2: launch budget exceeded"
fixture
head -c 3000 /dev/zero | tr '\0' 'x' > "$FX/memory/project.md"
expect_fail "over budget" "exceeds 2 KB" CLAUDE_CONTEXT_MAX_KB=2

# ── Scenario: on-demand table ────────────────────────────────────────────────

begin_test "W3: table lists a missing file"
fixture
printf '| `memory/ghost.md` | never |\n' >> "$FX/CLAUDE.md"
expect_fail "ghost row" "lists memory/ghost.md"

begin_test "W4: unreachable memory file"
fixture
printf 'orphan\n' > "$FX/memory/orphan.md"
expect_fail "orphan" "memory/orphan.md is neither @imported nor listed"

begin_test "W4: MEMORY.md and README.md are exempt"
fixture
out=$(lint env) || true
assert_not_contains "$out" "MEMORY.md is neither" "MEMORY.md exempt"
assert_not_contains "$out" "README.md is neither" "README.md exempt"

# ── Scenario: rules ──────────────────────────────────────────────────────────

begin_test "W5: rule without frontmatter"
fixture
printf 'Always read everything.\n' > "$FX/.claude/rules/global.md"
expect_fail "no frontmatter" "global.md has no YAML frontmatter"

begin_test "W5: rule with an empty paths list"
fixture
printf -- '---\ndescription: x\n---\nbody\n' > "$FX/.claude/rules/nopaths.md"
expect_fail "no paths" "nopaths.md has no paths: list"

begin_test "W6: dead glob"
fixture
printf -- '---\npaths:\n  - "src/**/*.ts"\n---\nbody\n' > "$FX/.claude/rules/dead.md"
expect_fail "dead glob" "glob 'src/**/*.ts' matches no file"

begin_test "W6: glob semantics (** spans dirs, * stays in one)"
fixture
mkdir -p "$FX/lib/deep/er"
printf '#!/bin/bash\n' > "$FX/lib/deep/er/x.sh"
rm "$FX/lib/build.sh"
out=$(lint env) && rc=0 || rc=$?
assert_eq "$rc" "0" "lib/**/*.sh matches lib/deep/er/x.sh"
printf -- '---\npaths:\n  - "lib/*.sh"\n---\nbody\n' > "$FX/.claude/rules/flat.md"
expect_fail "single star" "glob 'lib/*.sh' matches no file"

begin_test "W7: rule points to a missing memory file"
fixture
printf 'Also read `memory/nowhere.md`.\n' >> "$FX/.claude/rules/bash.md"
expect_fail "dangling pointer" "points to memory/nowhere.md"

# ── Scenario: .gitignore tracks the rules and nothing else under .claude/ ────

begin_test ".gitignore: .claude/rules/ tracked, local settings ignored"
if git -C "$REPO" check-ignore -q .claude/rules/bash.md; then
    fail ".claude/rules/bash.md is ignored"
else
    pass
fi
assert_exit0 "settings.local.json ignored" git -C "$REPO" check-ignore -q .claude/settings.local.json
assert_exit0 "settings.json ignored" git -C "$REPO" check-ignore -q .claude/settings.json

# ── Scenario: wired into make lint ───────────────────────────────────────────

begin_test "wired into make lint-context and ci-lint.sh"
assert_contains "$(cat "$REPO/scripts/ci-lint.sh")" "lint-claude-context.sh" "ci-lint.sh runs it"
assert_contains "$(make -s -C "$REPO" -n lint-context 2>/dev/null)" "lint-claude-context.sh" "make lint-context runs it"

finish
