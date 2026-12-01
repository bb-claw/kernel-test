# KT-004 — ci-release-promote-bypass: plan

**Story**: [`docs/stories/KT-004-ci-release-promote-bypass.md`](../stories/KT-004-ci-release-promote-bypass.md)
**Branch**: `fix/KT-004-ci-release-promote-bypass`
**Status**: shipped  # in-progress → shipped

> **Shipped & verified (2026-12-01).** Code hardening + ruleset fix both
> applied; proven by `ci-release` run `46698771626` promoting `v0.1.18` to
> `main` via the promote step (`d91e4e6..9b2cd4f main -> main`).
>
> **Root-cause correction:** the handoff's bypass hypothesis was wrong — hub
> and spoke had identical `bypass_actors`. The lever was the required
> status-check *context* (see Design decisions / Rollout item 1 below).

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

1. **Ruleset rejects the promote push** — `main` requires the status-check
   context `lint → programs → ci-test`, produced by `ci-branch.yml` only on
   `pull_request` (on the merge-test SHA). kernel-test merges PRs into `dev`
   with merge commits, so the commit that lands on `dev` — and is later
   promoted to `main` — never carries that context, and the direct promote
   push fails "is expected". (The SH-029/SH-060 design in shepherd's
   `DESIGN.md §12` assumes the promoted commit already carries the green check;
   that holds on the hub because its required `gate` context rides along, but
   not on kernel-test's `pull_request`-only context. The handoff's "promote
   actor lacks a bypass" theory was disproven: hub and spoke have identical
   `bypass_actors`.)
2. **`&&`-chained recipe strands state on rejection** — `tag … && push main &&
   push tag && checkout dev`: a rejected `main` push leaves a **local tag**
   already created (blocking the next retry with "tag already exists") and the
   working tree parked on `main` (no `checkout dev`), with no diagnosis of why.

---

## Goals

One-to-one with the story Gherkin Scenarios.

1. `main`'s required status-check context is one the promoted SHA carries
   (`patch`), so the promote push satisfies it (one-time ruleset edit;
   repo-admin — see Design decisions / Rollout). *(Supersedes the original
   "bypass the promote actor" framing — disproven; see Problems.)*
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
  audit enforces). `deletion` + `non_fast_forward` + a required check all stay;
  only the required *context* changed to one the promoted SHA carries.
- Changing kernel-test's merge strategy (merge commits stay, per CLAUDE.md) —
  the alternative way to make `lint → programs → ci-test` ride to `main`.
- Auto-detecting the ruleset state from CI (`fleet-audit`'s `branch-prot`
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

### Require `patch`, not the PR-only check (the actual unblock)

Investigation (empirical, not the handoff's hypothesis): the promoted SHA
carries exactly one check-run, `patch` (from `ci-patch.yml` on `push:
[dev, main]`), and never `lint → programs → ci-test` (from `ci-branch.yml` on
`pull_request`, run on the merge-test SHA). So requiring `lint → programs →
ci-test` on `main` can never be satisfied by a merge-commit promote.

Changed `main`'s required context to `patch`. The promoted SHA already carries
it from the push to `dev`, so the direct promote push passes. This is a GitHub
ruleset edit (repo-admin) — it cannot live in this repo. The full
`lint → programs → ci-test` gate remains mandatory on the **`dev`** ruleset, so
PR protection is unchanged. Alternatives rejected: adding a GitHub-Actions
bypass actor (less deterministic — needs an app-id; the existing admin bypass
already matches the hub and is not the lever); switching merge strategy to make
the PR check ride along (out of scope, repo-wide behaviour change).

### The ruleset edit is config, not code

The code change makes a rejection *survivable and self-explaining* (loud
diagnosis, no stranded tag, `dev` restored); the ruleset edit makes it *stop
happening*. Both shipped. The edit is recorded in Rollout for reproducibility.

---

## Breaking changes

- [x] None — strictly additive / internal. `ci-release-promote` keeps its
  name, preconditions (run on `dev`), and success behaviour; only failure
  handling and internal structure change.
- [ ] Yes

---

## Rollout

- [x] **Ruleset edit — DONE (2026-12-01, repo-admin on `bb-claw/kernel-test`).**
  `main` ruleset `27823296`: required status-check context changed
  `lint → programs → ci-test` → `patch`; `deletion`, `non_fast_forward`, and
  `bypass_actors` (RepositoryRole admin) left intact. Applied via:
  ```sh
  gh api repos/bb-claw/kernel-test/rulesets/27823296 > backup.json
  jq '{name,enforcement,conditions,bypass_actors,
       rules:[.rules[]|if .type=="required_status_checks"
         then .parameters.required_status_checks=[{"context":"patch"}] else . end]}' \
     backup.json > update.json
  gh api -X PUT repos/bb-claw/kernel-test/rulesets/27823296 --input update.json
  ```
  Verified: `ci-release` run `46698771626` promoted `v0.1.18` (`d91e4e6..9b2cd4f
  main -> main`) — success.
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

Full end-to-end verification (done 2026-12-01): ruleset edited → `gh workflow
run ci-release.yml -R bb-claw/kernel-test` (run `46698771626`) → success,
`main` FF'd by the promote step (`d91e4e6..9b2cd4f main -> main`), `v0.1.18`
tag pushed. `make fleet-audit` re-run in shepherd should now show the
`ci-release` cell `✅`.

---

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| main's required context is satisfiable by the promote (was: "bypass actor") | ruleset `27823296` edit — Rollout item 1; verified by run `46698771626` | ✅ |
| ci-release promotes end-to-end on a fresh version | `tests/ci/test-KT-004-ci-release-promote-bypass.sh:85` (sim) + real run `46698771626` (`v0.1.18`) | ✅ |
| promote failure is diagnosed, not silently stranded | `tests/ci/test-KT-004-ci-release-promote-bypass.sh:94` | ✅ |
| fleet-audit confirms the fix | `make fleet-audit` (shepherd) — re-run post-`v0.1.18` | ⚠️ pending re-run (ruleset + release both done) |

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
