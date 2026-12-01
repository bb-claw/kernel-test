---
id: KT-004
slug: ci-release-promote-bypass
status: shipped        # draft → ready → in-progress → shipped
created: 2026-12-01
owner: "@bb-claw"
branch: "fix/KT-004-ci-release-promote-bypass"
plan: "docs/plans/KT-004-ci-release-promote-bypass-plan.md"
---

# KT-004 — Unblock the automated `ci-release` promote path (main ruleset bypass)

For anyone cutting a kernel-test release (and for the shepherd `fleet-audit`
that watches it): the `ci-release` workflow's promote step fails on every run
because `main`'s branch ruleset requires two **PR-only** status checks
(`lint → programs → ci-test` and `resolve-pr`) that a direct fast-forward
promote push cannot carry, and the promote actor (`github-actions[bot]`) is
not in the ruleset's bypass list. `v0.1.17` only reached `main` out-of-band;
the automation is broken and the next release will fail identically. This
story makes the promote actor exempt from `main`'s required-status-checks
(mirroring the shepherd hub) and hardens `ci-release-promote` so the failure
is diagnosed loudly instead of silently stranding the tag push.

> **Shipped & verified (2026-12-01).** Both deliverables are done and the
> automation is proven end-to-end: `ci-release` run `46698771626` promoted
> `v0.1.18` to `main` *through the promote step itself* (`d91e4e6..9b2cd4f
> main -> main`), the first release not landed out-of-band.
>
> **Correction to the root cause.** Investigation disproved the handoff's
> bypass hypothesis: the `main` and hub rulesets already had **identical**
> `bypass_actors` (RepositoryRole admin). The real cause was the **required
> status-check context**. `main` required `lint → programs → ci-test`, which
> `ci-branch.yml` produces only on `pull_request` (on the merge-test SHA) — so
> a merge commit landing on `dev` never carries it, and the promoted SHA
> cannot satisfy it. **Fix applied to the ruleset:** require `patch` instead —
> the context `ci-patch.yml` produces on `push: [dev, main]`, which the
> promoted SHA already carries. PR protection is unchanged: the full
> `lint → programs → ci-test` gate stays mandatory on the `dev` ruleset. The
> code hardening (loud diagnosis, no stranded tag, `dev` restored) shipped in
> the same story and still guards any future rejection.

## 1. Who is the operator/user?

A kernel-test release operator (human or agent) who bumped `VERSION` on `dev`
and triggered `ci-release.yml`, or the `fleet-audit` tooling in `~/git/shepherd`
checking whether each spoke's `ci-release` last run is green.

## 2. When does the story fire?

- A `ci-release.yml` run on `dev` reaches the **"Run release-tier promotion
  (FF dev → main + tag)"** step (`make ci-release` → `ci-release-promote`,
  `Makefile:1166`), **or**
- a `make fleet-audit` run in shepherd (SH-057/062) reports
  `❌ ci-release · bb-claw/kernel-test`.

## 3. What does success look like?

A fresh release (new `VERSION`) run of `ci-release.yml` **succeeds**: the
promote step itself fast-forwards `main` to `dev` and pushes the new `v<VERSION>`
tag — no out-of-band PR needed. `make fleet-audit`'s `ci-release` cell for
kernel-test flips `❌ → ✅`. Mechanically checkable via the workflow run
conclusion and the audit output.

## 4. How urgent?

- [ ] Critical (correctness, regression, security)
- [x] High (workflow blocker — every future release fails the same way)
- [ ] Normal (enhancement, new feature)
- [ ] Low (nice-to-have, polish)

## 5. Happy path

```sh
# One-time (repo-admin on bb-claw/kernel-test): add the promote actor to the
# main ruleset's bypass list, matching bboortz/shepherd.
gh api repos/bboortz/shepherd/rulesets --jq '.[].id'      # read hub shape first
gh api repos/bb-claw/kernel-test/rulesets --jq '.[].id'   # find kernel-test main ruleset id
gh api repos/bb-claw/kernel-test/rulesets/<id> -X PUT ...  # add bypass_actors entry

# Then verify end-to-end:
#   1. bump VERSION on dev (0.1.17 is taken) via the normal PR flow
#   2. gh workflow run ci-release.yml -R bb-claw/kernel-test
# Expect: run success; main fast-forwarded by the promote step; v<VERSION> tag pushed.

make fleet-audit   # (in ~/git/shepherd) ci-release cell for kernel-test → ✅
```

## 6. Edge cases / failure modes

- **Promote push rejected by ruleset** → today the `&&`-chained recipe
  (`push main && push tag && checkout dev`) exits non-zero *after* the main
  push fails, so the **tag push never runs** and the working tree is left on
  `main`. Hardening: detect the "push declined due to repository rule
  violations" rejection and emit an actionable message naming the bypass-list
  fix, and always restore the `dev` checkout on exit.
- **Tag already exists** → already guarded (`v$version already exists — bump
  VERSION on dev before releasing`, exit 1). Unchanged.
- **Config drift re-breaks it later** → a ruleset edit that drops the bypass
  actor silently reintroduces the failure; `fleet-audit` is the backstop, but
  its `branch-prot` probe shows `❔` without a repo-admin (cross-org) token —
  note this limitation; do not claim remote auto-detection.
- **Alternative fix (align required-check context)** → make the required
  `main` check one that also runs on the promote ref, not only on
  `pull_request`. More invasive (changes CI topology); fallback only.

## 7. Out of scope

- **Weakening `main` protection wholesale** (dropping required checks) — this
  would regress the SH-060 branch-protection baseline the audit enforces.
  The fix is a *scoped bypass for the promote actor only*.
- Re-pinning the 6 spokes behind `v0.13.6-rc6` and the `ham-radio-compass`
  dep-alerts / PR #133 — separate fleet items from the same audit.
- Changing the SH-029 promote *design* (FF dev → main + tag). The design is
  correct; only kernel-test's ruleset configuration contradicts its
  assumption (`shepherd DESIGN.md §12`).
- Backfilling `v0.1.17` — already on `main` and tagged; nothing to redo.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: promote actor bypasses main's required-status-checks
  Given the main ruleset on bb-claw/kernel-test
  When  the promote actor pushes a fast-forward commit directly to main
  Then  the push is accepted without the PR-only checks
  And   "lint → programs → ci-test" / "resolve-pr" are not required of it

Scenario: ci-release promotes end-to-end on a fresh version
  Given VERSION on dev is a value with no existing tag
  When  ci-release.yml runs on dev
  Then  the run concludes success
  And   main is fast-forwarded to dev by the promote step
  And   a v<VERSION> tag is pushed

Scenario: promote failure is diagnosed, not silently stranded
  Given a main push rejected by a repository rule violation
  When  ci-release-promote runs
  Then  it prints an actionable message naming the bypass-list fix
  And   it restores the dev checkout before exiting non-zero
  And   it does not leave a dangling local tag that blocks the next retry

Scenario: fleet-audit confirms the fix
  Given a successful ci-release run on kernel-test
  When  make fleet-audit runs in shepherd
  Then  the ci-release cell for kernel-test is ✅
```

## 9. Capabilities delivered or extended

- NEW `cap.dev-cycle.ci-release-promote` — automated SH-029 dev→main
  fast-forward promote + tag push on `ci-release`, able to push `main`
  directly because the promote actor is a scoped bypass of `main`'s
  PR-only required checks; recipe fails loudly and restores `dev` on
  rejection.

New CAP ids go into `docs/CAPABILITIES.md` in the same PR.
`make verify-traceability` enforces the bidirectional link.

## References

- Handoff: `7dfce629-HANDOFF-kernel-test-ci-release.md` (fleet-audit 2026-12-01; failing run `46586475246`)
- Promote recipe: `Makefile:1166` (`ci-release-promote`, SH-029)
- Design assumption: `~/git/shepherd/DESIGN.md §12` (SH-029/SH-060)
- Hub reference: `bboortz/shepherd` `main` ruleset (`v0.13.6-rc5` promoted cleanly)
- Plan: `docs/plans/KT-004-ci-release-promote-bypass-plan.md`
- Acceptance test: `tests/ci/test-KT-004-ci-release-promote-bypass.sh`
- Capabilities: `docs/CAPABILITIES.md`
