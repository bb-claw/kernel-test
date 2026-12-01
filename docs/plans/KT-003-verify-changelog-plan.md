# KT-003 — verify-changelog: plan

**Story**: [`docs/stories/KT-003-verify-changelog.md`](../stories/KT-003-verify-changelog.md)
**Branch**: `feat/KT-003-verify-changelog`
**Status**: in-progress  # in-progress → shipped

---

## Situation

The shepherd fleet standardized a `verify-changelog` target (SH-063, merged):
every managed repo carries `scripts/verify-changelog.sh` wired into
`check-docs`, asserting the current `VERSION` is documented in
`CHANGELOG.md`. kernel-test had no `CHANGELOG.md` at all and no such target,
so `make fleet-audit` in shepherd would flag it as missing the contract.

---

## Problems to solve

1. **No `CHANGELOG.md`** — nothing records what shipped, when.
2. **No `verify-changelog` gate** — a PR could land without updating it.
3. **Fleet drift** — kernel-test doesn't carry the SH-063 canonical script,
   unlike the rest of the fleet.

---

## Goals

One-to-one with the story's Gherkin Scenarios.

1. `make verify-changelog` passes against `VERSION=0.1.16` via a non-empty
   `## [Unreleased]` section.
2. `check-docs` (and therefore `hook-push` / `ci-branch`) invokes it.
3. A missing `CHANGELOG.md` fails the check with a clear message.
4. `SKIP_CHANGELOG=1` bypasses it.

---

## Scope

Files / components changed:
- `scripts/verify-changelog.sh` — **new**; byte-identical copy of shepherd's
  canonical SH-063 script (no local fork, to track future fleet-wide fixes).
- `Makefile` — new `verify-changelog` target + `.PHONY` entry; `check-docs`
  prerequisite; help text line.
- `CHANGELOG.md` — **new**; Keep-a-Changelog format, seeded from KT-001 and
  KT-002 story content, with the KT-003 entry under `## [Unreleased]`.
- `docs/stories/KT-003-verify-changelog.md` — **new** story.
- `docs/stories/INDEX.md` — row added.
- `docs/CAPABILITIES.md` — `cap.dev-cycle.verify-changelog` registered.
- `tests/ci/test-KT-003-verify-changelog.sh` — **new**; acceptance test.

No changes to: `scripts/verify-plan-docs.sh`, `scripts/verify-index-status.sh`,
`.githooks/pre-push` (check-docs already runs there via `hook-push`).

---

## Non-goals

- A VERSION-bump-on-every-push gate (kernel-test has none today; out of
  scope for this story — see beaconry/healthy for that pattern).
- Auto-stamping `## [Unreleased]` to a versioned heading at release.
- Modifying the canonical script's semantics — any divergence should be
  proposed upstream in shepherd (SH-063 owns the contract).

---

## Design decisions

### Copy the script verbatim, don't reimplement

shepherd's `scripts/verify-changelog.sh` is the canonical SH-063 definition
used fleet-wide (accepts stamped heading OR non-empty Unreleased — the
"superset" rule that fits both camps). Copying it byte-for-byte means future
shepherd-side fixes can be re-synced without reconciling a local rewrite.

### `CHANGELOG.md` seeded from existing stories, not left empty

KT-001 and KT-002 already shipped without a changelog; backfilling their
summaries under a stamped `## [0.1.16]` heading keeps the file honest about
what actually happened, while KT-003 itself goes under `## [Unreleased]`
(kernel-test's existing convention is Unreleased-batching, not
stamp-per-version — see shepherd-fleet skill notes).

---

## Breaking changes

- [x] None — strictly additive. `check-docs` gains a new prerequisite but any
  repo state after this PR satisfies it (Unreleased is non-empty).

---

## Rollout

- [x] `README.md` — not updated; `make help` output covers the new target,
  matching how `verify-plan-docs`/`verify-index-status` were introduced.
- [ ] `memory/` files — n/a (no behavioural change to build/test pipeline).
- [x] `docs/CAPABILITIES.md` updated (`cap.dev-cycle.verify-changelog`)
- [x] `docs/stories/INDEX.md` row added (`in-progress`)

---

## Testing commands

```sh
sh scripts/verify-changelog.sh      # standalone: exit 0 expected
make verify-changelog               # via Makefile target
make check-docs                     # full doc-gate (plan + index + changelog)
bash tests/ci/test-KT-003-verify-changelog.sh
make ci-test                        # full Tier-2 suite
make verify-traceability            # CAP bidirectional link check
```

---

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| verify-changelog passes with non-empty Unreleased | `tests/ci/test-KT-003-verify-changelog.sh` Scenario 1 | ✅ |
| verify-changelog wired into check-docs | `tests/ci/test-KT-003-verify-changelog.sh` Scenario 2 | ✅ |
| verify-changelog fails when CHANGELOG.md missing | `tests/ci/test-KT-003-verify-changelog.sh` Scenario 3 | ✅ |
| SKIP_CHANGELOG=1 bypasses the check | `tests/ci/test-KT-003-verify-changelog.sh` Scenario 4 | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.dev-cycle.verify-changelog` | `tests/ci/test-KT-003-verify-changelog.sh` + `docs/CAPABILITIES.md#cap.dev-cycle.verify-changelog` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAPs from story §9 all appear in `docs/CAPABILITIES.md` | ✅ |
| `make verify-traceability` passes | ✅ |
| `make dev-test` passes | ✅ (see PR CI) |
| `memory/` files updated where applicable | n/a — no behavioural change |
