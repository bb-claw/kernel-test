---
id: KT-003
slug: verify-changelog
status: in-progress        # draft → ready → in-progress → shipped
created: 2026-12-01
owner: "@bb-claw"
branch: "feat/KT-003-verify-changelog"
plan: "docs/plans/KT-003-verify-changelog-plan.md"
---

# KT-003 — Adopt the fleet-standard `make verify-changelog` target (SH-063)

For anyone pushing or opening a PR against kernel-test: the shepherd fleet
standardized a `verify-changelog` check (SH-063, merged) that every managed
repo adopts verbatim, and kernel-test had no `CHANGELOG.md` at all. This story
brings in the canonical `scripts/verify-changelog.sh`, wires a `verify-changelog`
Makefile target into `check-docs` (so it runs at both `hook-push` and
`ci-branch`), and seeds `CHANGELOG.md` from the shipped KT-001/KT-002 stories
so the gate passes from day one.

## 1. Who is the operator/user?

A kernel-test contributor (human or agent) opening a PR, or the fleet-audit
tooling in `~/git/shepherd` checking whether kernel-test carries the
fleet-standard changelog gate.

## 2. When does the story fire?

- Every `make check-docs` invocation (local `hook-push`, server-side
  `ci-branch`), **or**
- a `make fleet-audit` run in shepherd scanning for the `verify-changelog`
  target's presence/wiring.

## 3. What does success look like?

`sh scripts/verify-changelog.sh` exits 0 against the current `VERSION`
(0.1.16) because `CHANGELOG.md` carries a non-empty `## [Unreleased]`
section. `make verify-changelog` and `make check-docs` both exit 0.
`.PHONY` and the help text list the new target.

## 4. How urgent?

- [ ] Critical (correctness, regression, security)
- [ ] High (workflow blocker, significant quality loss)
- [x] Normal (enhancement, new feature)
- [ ] Low (nice-to-have, polish)

## 5. Happy path

```sh
sh scripts/verify-changelog.sh
# verify-changelog: ok (0.1.16 documented under [Unreleased])
make verify-changelog   # same check via the fleet-uniform target
make check-docs         # verify-plan-docs + verify-index-status + verify-changelog
```

## 6. Edge cases / failure modes

- **CHANGELOG.md missing** → `FAIL: CHANGELOG.md missing at repo root`, exit 1.
- **Neither a stamped `## [vVERSION]`/`## [VERSION]` heading nor a non-empty
  `## [Unreleased]` section** → `FAIL: CHANGELOG.md has no entry for VERSION
  …`, exit 1; message names both acceptable forms.
- **Emergency bypass** → `SKIP_CHANGELOG=1 make verify-changelog` exits 0
  with a `skipped` message, for use only when documented in the PR.
- **`./VERSION` absent** → falls back to `.version` in `./package.json`;
  kernel-test has `VERSION`, so this path is untested here but is the same
  canonical script used fleet-wide.

## 7. Out of scope

- Enforcing VERSION-bump-on-every-push (kernel-test has no such pre-push
  gate today — unlike beaconry/healthy's stamp-per-version convention).
- Auto-stamping `## [Unreleased]` → `## [vX]` at release time (manual, as in
  shepherd/homelab/forge).
- Changing `scripts/verify-changelog.sh` itself — it is copied verbatim from
  `~/git/shepherd/scripts/verify-changelog.sh` (SH-063 canonical script) so
  kernel-test tracks future fleet-wide fixes without local drift.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: verify-changelog passes with a non-empty Unreleased section
  Given CHANGELOG.md has content under "## [Unreleased]"
  And   VERSION is 0.1.16
  When  make verify-changelog runs
  Then  it exits 0

Scenario: verify-changelog is wired into check-docs
  Given the Makefile
  When  make -n check-docs is dry-run
  Then  scripts/verify-changelog.sh appears in the output

Scenario: verify-changelog fails when CHANGELOG.md is missing
  Given a repo copy without CHANGELOG.md
  When  sh scripts/verify-changelog.sh runs
  Then  it exits 1 with "CHANGELOG.md missing"

Scenario: SKIP_CHANGELOG=1 bypasses the check
  Given any repo state
  When  SKIP_CHANGELOG=1 sh scripts/verify-changelog.sh runs
  Then  it exits 0 with a "skipped" message
```

## 9. Capabilities delivered or extended

- NEW `cap.dev-cycle.verify-changelog` — fleet-standard CHANGELOG freshness
  gate (SH-063), wired into `check-docs` alongside `verify-plan-docs` and
  `verify-index-status`.

New CAP ids go into `docs/CAPABILITIES.md` in the same PR.
`make verify-traceability` enforces the bidirectional link.

## References

- Plan: `docs/plans/KT-003-verify-changelog-plan.md`
- Acceptance test: `tests/ci/test-KT-003-verify-changelog.sh`
- Capabilities: `docs/CAPABILITIES.md`
- Canonical script: `~/git/shepherd/scripts/verify-changelog.sh` (SH-063)
