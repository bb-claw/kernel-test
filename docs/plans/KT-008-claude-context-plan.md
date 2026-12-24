# KT-008 — claude-context: plan

**Story**: [`docs/stories/KT-008-claude-context.md`](../stories/KT-008-claude-context.md)
**Branch**: `docs/claude-context-diet` (PR #162)
**Status**: shipped  # in-progress → shipped

---

## Situation

`CLAUDE.md` `@imported` eight files, seven of them from `memory/`. Imports load
in full at session start, so every session began with ~82 KB of project
context. PR #162's first revision moved five files to an on-demand table and
added three path-scoped rules, bringing that to ~41 KB. Reviewing it found
rules that gave wrong advice, missing coverage, stale memory docs, and nothing
to stop the layout from rotting.

---

## Problems to solve

1. **`shell.md` sent host scripts to Toybox pitfalls.** It matched `lib/`,
   `scripts/` and `tests/ci/` (bash) with "Toybox sh hides exit codes". Their
   pitfalls are in a different section.
2. **`vm-tests.md` matched C code.** It covered `tests/ns/**` and
   `tests/programs/**` and demanded a `test-inventory.md` update the hooks
   don't require for them, while missing `tests/001_smoke.sh`.
3. **No pointer for the C programs** (compile baseline, codegraph). The
   `codebase-analysis.md` row described the wrong thing.
4. **The PR review checklist went missing at launch.** It lives in
   `code-quality.md`, now on demand, but the only trigger was "edit a shell
   script".
5. **`memory/README.md` said everything auto-loads**, and `MEMORY.md` was
   stale (21 tests, 7 profiles, no `codebase-analysis.md`).
6. **No guard.** The CLAUDE.md line limit ignores imports, so context creep,
   dead globs, orphaned files and absolute imports would all go unnoticed.

---

## Goals

1. Layout passes, launch context ≤ 48 KB.
2. Imports repo-relative and present.
3. Budget enforced.
4. Every memory file reachable (README/MEMORY exempt).
5. Rules path-scoped, globs live with Claude Code semantics, pointers real.
6. `.gitignore` tracks `.claude/rules/` only.

---

## Scope

- `.claude/rules/`:
  - `bash.md` (new, replaces `shell.md`): `lib/`, `scripts/`, `tests/ci/`,
    `.githooks/`, `Makefile` → Bash Lib Script Pitfalls.
  - `vm-tests.md`: now `tests/custom/**`, `tests/001_smoke.sh` and
    `lib/initramfs.sh` → Toybox sections + `test-inventory.md`.
  - `c-programs.md` (new): `tests/programs/**`, `tests/ns/**` → C baseline,
    codegraph, wiring steps.
  - `configs.md`: adds `lib/build.sh` (per-profile handling).
- `CLAUDE.md`: the on-demand table now also triggers `code-quality.md` on
  "open a PR / change a hook", the `codebase-analysis.md` row is corrected,
  and the table notes that `make lint` checks it.
- `scripts/lint-claude-context.sh` (new): checks W1–W7. It is wired into
  `make lint-context` and `scripts/ci-lint.sh`, and so into `make lint`,
  pre-push and CI.
- `memory/README.md`, `memory/MEMORY.md`: describe launch vs on-demand; fixed
  stale counts.
- `memory/code-quality.md`, `memory/workflows.md`: one-line mentions of the
  new check (both at the 150-line cap, so edited in place).
- Story, plan, CAPABILITIES, INDEX, CHANGELOG.

No changes to: the content of the memory files, `scripts/lint-context.sh`
(line limits), the user-level `~/.claude/CLAUDE.md`.

---

## Non-goals

- Trimming memory content (story §7).
- Automated measurement of real session token use.

---

## Design decisions

### A separate guard script, not more checks in `lint-context.sh`

`lint-context.sh` is a pure size check, and its unit tests build fixture
repos with bare memory files. A reachability check there would turn those
fixtures into failures. The new script has its own fixtures; both run from the
same two entry points.

### Same glob semantics as Claude Code

`**` spans directories, `*` and `?` stay within one path segment. The guard
translates `paths:` globs with exactly those rules and matches them against
tracked files (`git ls-files`, or `find` in non-git fixtures). A glob that
passes the guard therefore really fires in a session.

### Rules must declare `paths:`

A rule without `paths:` loads in every session. That's legal in Claude Code,
but here it would quietly undo the diet, so the guard rejects it.

### Budget of 48 KB, overridable

Today's launch context is 41 KB; 48 KB leaves room for normal growth of
`project.md` / `workflows.md` and catches the next accidental `@import` of a
20–30 KB file. `CLAUDE_CONTEXT_MAX_KB` overrides it.

---

## Breaking changes

- [x] None for users. For contributors: `make lint` now fails on the layout
  regressions above.

---

## Rollout

- [x] `README.md`: no make target or variable changed for users
- [x] `memory/` files updated (README.md, MEMORY.md, code-quality.md, workflows.md)
- [x] `docs/CAPABILITIES.md`: `cap.dev-cycle.claude-context`
- [x] `docs/stories/INDEX.md` row → `shipped` (PR #162 merged as a521fcf)

---

## Testing commands

```sh
bash tests/ci/test-KT-008-claude-context.sh   # 31/31
scripts/lint-claude-context.sh                # dev before the PR: 2 FAIL (absolute import, 82 KB > 48 KB)
make lint && make ci-test && make verify-traceability && make check-docs
```

---

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| the layout passes and fits the launch budget | `tests/ci/test-KT-008-claude-context.sh` "valid layout passes", "the real repo passes" | ✅ |
| imports must be repo-relative and exist | `tests/ci/test-KT-008-claude-context.sh` W1 ×2 | ✅ |
| launch budget is enforced | `tests/ci/test-KT-008-claude-context.sh` W2 | ✅ |
| every memory file is reachable | `tests/ci/test-KT-008-claude-context.sh` W3, W4 ×2 | ✅ |
| rules are path-scoped with live globs and real pointers | `tests/ci/test-KT-008-claude-context.sh` W5 ×2, W6 ×2, W7 | ✅ |
| .gitignore tracks only the rules | `tests/ci/test-KT-008-claude-context.sh` ".gitignore" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.dev-cycle.claude-context` | `tests/ci/test-KT-008-claude-context.sh` + `docs/CAPABILITIES.md#cap.dev-cycle.claude-context` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAPs from story §9 all appear in `docs/CAPABILITIES.md` | ✅ |
| `make verify-traceability` passes | ✅ |
| `make dev-test` passes | ✅ paths=64/71 (90%), 372s, `SEED=674621439` |
| `memory/` files updated where applicable | ✅ |

### Lens 4 — Live session

When `scripts/lint-claude-context.sh` was edited in the session that wrote this
plan, Claude Code injected `.claude/rules/bash.md` into the context as a system
reminder. This is direct evidence that path-scoped rules load on a matching
file (the first revision listed this as "not tested").

### Lens 5 — Post-merge (2026-12-24)

CI on PR #162: `lint → programs → ci-test` pass (2m0s). On merged `dev`
(a521fcf), `scripts/lint-claude-context.sh` reports `launch context 41 KB / 48 KB
(CLAUDE.md + 2 imports)` with no failures.

