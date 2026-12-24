---
id: KT-008
slug: claude-context
status: shipped        # draft → ready → in-progress → shipped
created: 2026-12-24
owner: "@bb-claw"
branch: "docs/claude-context-diet"
plan: "docs/plans/KT-008-claude-context-plan.md"
---

# KT-008 — Claude Code launch context: core memory at launch, the rest on demand

For the maintainer working in this repo with Claude Code. `CLAUDE.md`
`@imports` almost all of `memory/`, and `@imports` load in full at the start of
every session: **82 KB of project context before the first prompt**, mostly
irrelevant to the task at hand. It also imported a personal file by absolute
path (`/home/benni/.claude/RTK.md`), which breaks for any other checkout owner.
Only the core files should load at launch; the rest should arrive when the work
touches them. The CLAUDE.md line limit can't catch a regression, because
imports don't count toward it.

## 1. Who is the operator/user?

The maintainer, starting several Claude Code sessions a day in this repo and
its sibling clones, and paying per token for context that is usually unused.

## 2. When does the story fire?

At every session start (launch context). Again whenever Claude opens a
shell script, VM test, C program, config fragment or preset (path-scoped
rule). And at every `make lint` / pre-push / CI run (the guard).

## 3. What does success look like?

- Launch context (`CLAUDE.md` + its `@imports`) ≤ 48 KB; it is 41 KB now.
- Each memory file is reachable: either imported, or listed with a trigger
  under "Read on demand".
- Opening a matching file injects a rule that names the right memory file
  *and section* (bash pitfalls for `lib/`, Toybox pitfalls for VM tests, the C
  baseline for `tests/programs`).
- `make lint` fails on any regression: an absolute import, a missing file, an
  unreachable memory file, a rule without `paths:`, a dead glob, or a budget
  overrun.

## 4. How urgent?

- [x] Normal: a cost and focus improvement, not a correctness fix.

## 5. Happy path

```
make lint
# [lint-claude-context] ok:   launch context 41 KB / 48 KB (CLAUDE.md + 2 imports)
# [lint] all checks passed
# Claude opens lib/report.sh → .claude/rules/bash.md is injected:
#   "read 'Bash Lib Script Pitfalls' in memory/code-quality.md …"
```

## 6. Edge cases / failure modes

- A rule without `paths:` loads in every session, which silently undoes the
  diet. It is rejected.
- Glob semantics follow Claude Code: `**` spans directories, `*` stays in one.
  The guard uses the same semantics, so a "live" glob really fires.
- `lib/` and `scripts/` are bash, not Toybox. A rule that sends Claude to the
  Toybox pitfalls for host scripts is misleading (the first revision did this).
- C sources under `tests/ns` / `tests/programs` don't get a `test-inventory.md`
  entry, so the inventory rule must not match them.
- `memory/MEMORY.md` (index) and `memory/README.md` are exempt from the
  reachability check.
- `.gitignore` must track `.claude/rules/` but keep `settings*.json` ignored.

## 7. Out of scope

- Shrinking or restructuring `memory/*.md` content. Moving a file between
  launch and on-demand is a one-line change the guard supports.
- Changing the user-level `~/.claude/CLAUDE.md`.
- Measuring real token use per session (`/context` is the manual check).

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: the layout passes and fits the launch budget
  Given CLAUDE.md imports project.md and workflows.md and lists the rest on demand
  When  make lint runs
  Then  lint-claude-context reports launch context ≤ 48 KB and exits 0

Scenario: imports must be repo-relative and exist
  Given CLAUDE.md imports an absolute path, or a missing file
  When  lint-claude-context runs
  Then  it exits 1 naming the import

Scenario: launch budget is enforced
  Given imports that push launch context over CLAUDE_CONTEXT_MAX_KB
  When  lint-claude-context runs
  Then  it exits 1 with the size and the remedy

Scenario: every memory file is reachable
  Given a memory file that is neither imported nor listed, or a table row for a missing file
  When  lint-claude-context runs
  Then  it exits 1 naming the file
  And   MEMORY.md and README.md are exempt

Scenario: rules are path-scoped with live globs and real pointers
  Given a rule without frontmatter, an empty paths list, a dead glob, or a pointer to a missing memory file
  When  lint-claude-context runs
  Then  it exits 1 naming the rule and the problem
  And   ** spans directories while * does not

Scenario: .gitignore tracks only the rules
  Then  .claude/rules/*.md is tracked and .claude/settings*.json stays ignored
```

## 9. Capabilities delivered or extended

- NEW `cap.dev-cycle.claude-context` — launch context limited to core memory
  under a 48 KB budget; the rest is reachable on demand via a CLAUDE.md table
  and path-scoped rules; all of it enforced by `make lint`.

## References

- Plan: `docs/plans/KT-008-claude-context-plan.md`
- Acceptance test: `tests/ci/test-KT-008-claude-context.sh`
- Guard: `scripts/lint-claude-context.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/162
- Claude Code memory docs: https://code.claude.com/docs/en/memory
