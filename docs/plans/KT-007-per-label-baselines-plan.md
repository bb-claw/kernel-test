# KT-007 — per-label-baselines: plan

**Story**: [`docs/stories/KT-007-per-label-baselines.md`](../stories/KT-007-per-label-baselines.md)
**Branch**: `feat/KT-007-per-label-baselines`
**Status**: shipped  # in-progress → shipped

---

## Situation

`make baseline` / `make warnings-baseline` are two inline Makefile recipes:
`find … | sort | tail -1`, then `ln -sfn` it to `reports/baseline` (or
`warnings-baseline`). `report.sh` and `warnings.sh` diff every run against
that one link. KT-006 made "previous run" label- and series-aware. Baselines
are still global and picked by name, and in the shared reports dir that means
the newest `stable-rc-*` run.

---

## Problems to solve

1. **Wrong run pinned**: "latest" is by name, so it's the newest stable-rc
   run whichever clone runs the target.
2. **One baseline for every label**: a mainline run gets diffed against a
   stable-rc baseline, and vice versa.
3. **Series collision**: the 7.1.y / 7.2.y / rolling stable-rc clones share
   one label, so a label-wide pin from one clone would overwrite the
   others'.
4. **Links read as runs**: `config-archive.sh` walks symlinks and skips only
   the literal name `baseline`, so new `baseline-*` links would be indexed as
   report runs.

---

## Goals

1. `make baseline` pins the newest run of the clone's own label → `baseline-<label>`.
2. `RUN=` pins a given run; `BASELINE_SERIES=1` pins `…-<label>-<series>`.
3. Clear errors: no runs for the label, bad `RUN=`, bad kind.
4. report.sh / warnings.sh diff only against the run's own label's pin.
5. A series pin beats the label pin; the label pin covers the other series.
6. No pin for the label → no baseline diff.
7. A legacy global link is honoured for its own label only, and loses to a label pin.
8. Baseline links are never runs (diff.sh, prev-run pairing, config-archive).

---

## Scope

- `lib/baseline.sh` (new): `baseline.sh KIND [RUN]`. Derives the clone's
  label, picks its newest run by stamp, writes the link, and warns about a
  legacy global link.
- `lib/common.sh`:
  - `derive_report_label`: report.sh's LABEL rules, moved here so
    baseline.sh uses the exact same ones.
  - `report_baseline_name`, and `report_baseline_for` (lookup order: series
    pin, then label pin, then a legacy link with the same label).
- `lib/report.sh`: `LABEL=$(derive_report_label …)`; the baseline diff uses
  `report_baseline_for`.
- `lib/warnings.sh`: the warnings baseline diff uses `report_baseline_for`.
- `Makefile`: `baseline` / `warnings-baseline` call `lib/baseline.sh`, with
  `RUN=` and `BASELINE_SERIES=`; help text updated.
- `scripts/config-archive.sh`: skips `baseline`, `baseline-*` and `warnings-baseline*`.
- Tests: `tests/ci/test-KT-007-per-label-baselines.sh`;
  `tests/ci/test-common.sh` (derivation + names);
  `tests/ci/test-config-archive.sh` (links not indexed).
- Docs: story, plan, CAPABILITIES, INDEX, CHANGELOG, README, CLAUDE.md,
  `memory/workflows.md`, `memory/project.md`.

No changes to: `install.sh` / `install-fast.sh` LABEL derivation (they also
detect `stable-rc` from the tree name, which is a different rule set on
purpose), `scripts/migrate-reports.sh` (a one-time legacy migration; it
still updates a legacy `baseline` link), or the report dir naming.

---

## Non-goals

- Unpin / list targets (story §7).
- Auto-migrating legacy global links.

---

## Design decisions

### Symlinks at top level, named `<kind>-<label>[-<series>]`

Every run listing already uses `find -type d`, which skips symlinks, so the
links can't be mistaken for runs there. Rejected: a `reports/.baselines/`
subdir. It is a real directory, and every `find -type d` listing would
pick it up as a run unless every reader learned to exclude it.

### Lookup: series pin, then label pin, then same-label legacy link

The series pin exists for the shared `stable-rc` label. The label pin is the
default. The legacy link stays useful on hosts that already have one, but the
same-label check keeps it from reintroducing the cross-label diff.

### Derive the label exactly as report.sh does

`make baseline` in a clone must pin under the label that clone's `make all`
writes. That rule (LABEL → STABLE_RELEASE → linux-next tree → vX.Y.Z →
mainline) now lives in one function, `derive_report_label`, which both use.

---

## Breaking changes

- [x] Yes, CLI / output:
  - `make baseline` / `make warnings-baseline` now write
    `reports/baseline-<label>` / `warnings-baseline-<label>` instead of the
    global `reports/baseline` / `warnings-baseline`.
  - They fail when the clone's label has no runs yet (the old targets failed
    only when there were no runs at all).
  - New variables: `RUN=`, `BASELINE_SERIES=`. README, CLAUDE.md and
    `memory/workflows.md` are updated.

---

## Rollout

- [x] `README.md` updated (make targets table)
- [x] `memory/` files updated (workflows.md, project.md); CLAUDE.md key command
- [x] `docs/CAPABILITIES.md`: `cap.report.per-label-baseline`
- [x] `docs/stories/INDEX.md` row → `shipped` (PR #165 merged as 5bb92b3)

---

## Testing commands

```sh
bash tests/ci/test-KT-007-per-label-baselines.sh   # 28/28; 17 fail without the lib/Makefile change
bash tests/ci/test-config-archive.sh               # 10/10; index check fails without the skip
bash tests/ci/test-common.sh                       # 45/45
make ci-test && make lint && make verify-traceability && make dev-test
```

---

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| make baseline pins the clone's own label | `tests/ci/test-KT-007-per-label-baselines.sh` "pins the newest run…", "label auto-derived…", "make baseline / warnings-baseline call lib/baseline.sh" | ✅ |
| RUN= and BASELINE_SERIES=1 | `tests/ci/test-KT-007-per-label-baselines.sh` "baseline RUN=", "BASELINE_SERIES=1" | ✅ |
| clear errors | `tests/ci/test-KT-007-per-label-baselines.sh` "clear error when the label has no runs" | ✅ |
| a run diffs only against its own label's pin | `tests/ci/test-KT-007-per-label-baselines.sh` "stable-rc run uses baseline-stable-rc" | ✅ |
| series pin beats label pin; label pin covers other series | `tests/ci/test-KT-007-per-label-baselines.sh` "series pin beats…", "label pin applies…" | ✅ |
| no pin for the label → no baseline diff | `tests/ci/test-KT-007-per-label-baselines.sh` "no pin for the label" | ✅ |
| legacy global link for its own label only | `tests/ci/test-KT-007-per-label-baselines.sh` "legacy reports/baseline…", "legacy link loses…" | ✅ |
| baseline links are not runs | `tests/ci/test-KT-007-per-label-baselines.sh` "baseline links are not runs"; `tests/ci/test-config-archive.sh` "links are skipped" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.report.per-label-baseline` | `tests/ci/test-KT-007-per-label-baselines.sh` + `docs/CAPABILITIES.md#cap.report.per-label-baseline` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAPs from story §9 all appear in `docs/CAPABILITIES.md` | ✅ |
| `make verify-traceability` passes | ✅ |
| `make dev-test` passes | ✅ paths=64/71 (90%), 235s, `SEED=758313820` |
| `memory/` files updated where applicable | ✅ |

### Lens 4 — Real-host check (post-merge, 2026-12-24)

CI on PR #165: `lint → programs → ci-test` pass (2m7s). The four stable clones
on bb-82jq were fast-forwarded to 5bb92b3; `stable-rc-7.1` / `-7.2` were moved
off the stale `feat/KT-002` branch first.

For each clone, this is what `make baseline` would pin, computed read-only
with the clone's own preset (`LABEL` / `STABLE_RELEASE` / `KERNEL_TREE`) over
the real reports dir. Nothing was written; the reports dir holds 0 symlinks.
Before KT-007, **every** clone would have pinned the last dir by name,
`stable-rc-7.3-2026-12-21_23-02-15-v7.3.11-rc1`, into one global link.

| Clone | Derived label | `make baseline` pins |
|---|---|---|
| `kernel-test` | mainline | `baseline-mainline` → `mainline-7.4-2026-12-24_09-35-05-v7.4-rc5` |
| `kernel-test-stable` | stable | `baseline-stable` → `stable-7.3-2026-12-19_17-42-16-v7.3.10` |
| `kernel-test-stable-rc` | stable-rc | `baseline-stable-rc` → `stable-rc-7.3-2026-12-21_23-02-15-v7.3.11-rc1` |
| `kernel-test-stable-rc-7.1` | stable-rc | same label-wide pin (newest stable-rc is 7.3) — use `RUN=<7.1 run> BASELINE_SERIES=1` |
| `kernel-test-stable-rc-7.2` | stable-rc | same — use `RUN=<7.2 run> BASELINE_SERIES=1` |
| `kernel-test-next` | next | `baseline-next` → `next-7.2-2026-11-28_14-30-21-v7.2-rc6` |

The 7.1 / 7.2 rows confirm the documented edge case (story §6): in the pinned
series clones a plain `make baseline` picks the label's newest run overall.

