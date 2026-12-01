# KT-004 — ci-release-promote-bypass: plan

**Story**: [`docs/stories/KT-004-ci-release-promote-bypass.md`](../stories/KT-004-ci-release-promote-bypass.md)
**Branch**: `fix/KT-004-ci-release-promote-bypass`
**Status**: shipped  # in-progress → shipped

> **Shipped scope:** the code hardening only. The one-time GitHub ruleset
> bypass (Rollout item 1) is **deferred by decision** — not applied with this
> story. Until it lands, `ci-release` still rejects the promote push but now
> fails loudly with the remedy and leaves no dangling tag. The two end-to-end
> Gherkin rows below stay ⚠️ (pending ruleset).

---

## Situation

`bb-claw/kernel-test`'s `ci-release` promote step pushes `main` directly
(`git push origin main`) after a fast-forward of `dev`. `main`'s branch ruleset
requires two PR-only status checks (`lint → programs → ci-test`, `resolve-pr`),
and the promote actor (`github-actions[bot]`) is not in the ruleset's bypass
list, so the push is rejected on every run (failing runs `46586475246`,
`46585832793`, `46585521347`; surfaced by `make fleet-audit` 2026-12-01).
`v0.1.17` only reached `main` out-of-band via a PR. The automation will keep
failing until (a) the ruleset grants the promote actor a bypass and (b) the
recipe stops stranding state on rejection.

---

## Problems to solve

1. **Ruleset rejects the promote push** — the promote actor lacks a bypass of
   `main`'s PR-only required checks (the SH-029/SH-060 design in shepherd's
   `DESIGN.md §12` assumes the promoted commit already carries the green check;
   that assumption does not hold for kernel-test's PR-scoped checks).
2. **`&&`-chained recipe strands state on rejection** — `tag … && push main &&
   push tag && checkout dev`: a rejected `main` push leaves a **local tag**
   already created (blocking the next retry with "tag already exists") and the
   working tree parked on `main` (no `checkout dev`), with no diagnosis of why.

---

## Goals

One-to-one with the story Gherkin Scenarios.

1. The promote actor bypasses `main`'s required checks (one-time ruleset edit;
   manual, repo-admin — see Design decisions / Rollout).
2. `ci-release` promotes end-to-end on a fresh `VERSION`: `main` fast-forwarded
   by the promote step, `v<VERSION>` tag pushed, tree restored to `dev`.
3. A ruleset-rejected `main` push is diagnosed with the concrete bypass remedy,
   restores `dev`, and leaves no dangling local tag.
4. `make fleet-audit` flips kernel-test's `ci-release` cell `❌ → ✅` after the
   next successful release.

---

## Scope

Files / components changed:
- `scripts/ci-release-promote.sh` — **new.** Hardened SH-029 promote logic
  extracted from the Makefile recipe (matches the `test-affected` /
  `verify-changelog` script-per-contract-entry-point convention). Pushes `main`
  first, tags only after acceptance, diagnoses rejections, restores `dev` via
  an EXIT trap. `REMOTE` overridable for sandbox testing.
- `Makefile` — `ci-release-promote` recipe now calls
  `@sh scripts/ci-release-promote.sh`; inline shell removed.
- `tests/ci/test-KT-004-ci-release-promote-bypass.sh` — **new.** Exercises the
  script against local bare remotes (accepting + pre-receive-rejecting).
- `docs/CAPABILITIES.md` — new `cap.dev-cycle.ci-release-promote`.
- `CHANGELOG.md`, `VERSION` (0.1.17 → 0.1.18), `docs/stories/INDEX.md`,
  story frontmatter.

No changes to: `main` branch protection *policy* (required checks stay — only a
scoped bypass is added, out of band); `ci-release` / `ci-release-promote` make
target names; the SH-029 promote design.

---

## Non-goals

- Weakening `main` protection wholesale (would regress the SH-060 baseline the
  audit enforces). The fix is a scoped per-actor bypass only.
- Auto-detecting the ruleset bypass from CI (`fleet-audit`'s `branch-prot`
  probe needs a repo-admin cross-org token; it shows `❔` without one).
- The other items from the same audit (6 spokes behind `v0.13.6-rc6`;
  `ham-radio-compass` dep-alerts / PR #133).
- Backfilling `v0.1.17` (already on `main` and tagged).

---

## Design decisions

### Push `main` before creating the tag

The original recipe tagged `HEAD` *then* pushed. On a rejected push the local
tag survived and blocked the next run's "tag already exists" guard. Reordering
to **FF → push main → tag → push tag** means the tag only ever exists once
`main` is accepted remotely, so a rejected push is structurally clean (no
dangling tag). The tag-push-failure path additionally deletes the just-created
local tag. Idempotent on re-run (FF/push become no-ops if already promoted).

### Logic in a script, not inline Makefile shell

Mirrors `scripts/test-affected.sh` and `scripts/verify-changelog.sh`. Makes the
rejection/cleanup behaviour unit-testable against local bare remotes without a
full Makefile copy, and keeps the recipe a one-liner.

### The ruleset bypass is manual, not code

The actual unblock is a GitHub ruleset edit requiring repo-admin on
`bb-claw/kernel-test`. It cannot be committed to this repo. The code change
makes the failure *survivable and self-explaining*; the ruleset edit makes it
*stop happening*. Both are required; the ruleset edit is tracked in Rollout.

---

## Breaking changes

- [x] None — strictly additive / internal. `ci-release-promote` keeps its
  name, preconditions (run on `dev`), and success behaviour; only failure
  handling and internal structure change.
- [ ] Yes

---

## Rollout

- [ ] **Ruleset bypass (manual, repo-admin on `bb-claw/kernel-test`)** —
  **DEFERRED (not done with this story, by decision).** Remains the open action
  that actually unblocks `ci-release`. Read the hub shape and mirror it:
  ```sh
  gh api repos/bboortz/shepherd/rulesets --jq '.[].id'      # inspect bypass_actors
  gh api repos/bb-claw/kernel-test/rulesets --jq '.[].id'   # find the main ruleset id
  gh api repos/bb-claw/kernel-test/rulesets/<id> -X PUT ...  # add the promote actor to bypass_actors
  ```
- [x] `README.md` — no change (no new/renamed public make target or variable;
  `ci-release-promote` is a CI-only contract entry point).
- [x] `memory/` — no change (promote path is a shepherd dev-cycle contract, not
  kernel-test harness behaviour documented in memory).
- [x] `docs/CAPABILITIES.md` updated (`cap.dev-cycle.ci-release-promote`).
- [ ] `docs/stories/INDEX.md` row updated to `shipped` (at ship).

---

## Testing commands

```sh
bash tests/ci/test-KT-004-ci-release-promote-bypass.sh
# Expected: 18 passed, 0 failed

make ci-test
# Expected: all tests pass

make lint && make verify-traceability && sh scripts/verify-changelog.sh
# Expected: all exit 0
```

Full end-to-end verification (needs the ruleset bypass in place, repo-admin):
bump `VERSION` on `dev` via PR → `gh workflow run ci-release.yml -R
bb-claw/kernel-test` → expect run success, `main` FF'd by the promote step, new
tag pushed → `make fleet-audit` cell `❌ → ✅`.

---

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| promote actor bypasses main's required-status-checks | ruleset edit — Rollout item 1 (repo-admin; not unit-testable) | ⚠️ deferred — ruleset not changed by decision |
| ci-release promotes end-to-end on a fresh version | `tests/ci/test-KT-004-ci-release-promote-bypass.sh:85` (simulated accept); real run pending ruleset | ✅ code / ⚠️ e2e |
| promote failure is diagnosed, not silently stranded | `tests/ci/test-KT-004-ci-release-promote-bypass.sh:94` | ✅ |
| fleet-audit confirms the fix | `make fleet-audit` (shepherd) post-release | ⚠️ deferred — pending ruleset + next release |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.dev-cycle.ci-release-promote` | `tests/ci/test-KT-004-ci-release-promote-bypass.sh` + `docs/CAPABILITIES.md#capdev-cycleci-release-promote` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAPs from story §9 all appear in `docs/CAPABILITIES.md` | ✅ |
| `make verify-traceability` passes | ✅ |
| `make dev-test` passes | ⚠️ n/a — CI-contract change, not a VM decision path |
| `memory/` files updated where applicable | ✅ n/a |
