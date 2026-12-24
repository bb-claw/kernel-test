# KT-006 — report-run-pairing: plan

**Story**: [`docs/stories/KT-006-report-run-pairing.md`](../stories/KT-006-report-run-pairing.md)
**Branch**: `slob/report-label-linux-next` (PR #163)
**Status**: shipped  # in-progress → shipped

---

## Situation

`report.sh`, `warnings.sh` and `diff.sh` each find "the previous run" by
reading the label back from report dir names with `${name%%-*}` and keeping the
last same-label dir in **name** order. PR #163 started as a fix for
`linux-next` (cut to `linux`). Checked against the real data repo, the same
parsing breaks the labels that are actually written: the presets write
`stable-rc` (409 runs, **0** with `diff-prev.txt`) and `next`, and `stable`
runs are paired with `stable-rc` runs. No `linux-next-*` dir exists at all.

---

## Problems to solve

1. **Label read back wrong** — any label with a `-`, or outside the fixed list
   `mainline|stable|longterm|linux-next`, became a different label. Impact:
   stable-rc/next runs never got a test diff; stable runs got the wrong one.
2. **"Previous" picked by name, not time** — the loop kept the last match in
   `sort` order, which can be a *later* run, and with one label spanning
   7.1.y/7.2.y/7.3.y it picks across series.
3. **"Newest" picked by name** — bare `make diff` and `make warnings` took the
   last dir by name, so any `stable-rc-*` dir beat a newer `mainline-*` run.
4. **Five copies of the same loop** — nobody saw that all five shared the bug.

---

## Goals

1. stable-rc run → previous stable-rc run of its series (tests + warnings).
2. stable run → never a stable-rc run.
3. next / linux-next runs → their own label.
4. New series → newest earlier run of the label.
5. First run of a label → no diff, no cross-label fallback.
6. Bare `make diff` → newest run by time; clear error without a predecessor.

---

## Scope

- `lib/common.sh` — `REPORT_NAME_RE` / `REPORT_STAMP_RE`; `_report_parse`
  (sets `RP_LABEL RP_SERIES RP_STAMP`, no subshell); `report_label_of`,
  `report_series_of`, `report_stamp_of`, `report_newest_run`,
  `report_prev_run`.
- `lib/report.sh` — diff-prev target = `report_prev_run`.
- `lib/warnings.sh` — default run dir = `report_newest_run`; previous run =
  `report_prev_run`.
- `lib/diff.sh` — bare mode = newest run + its `report_prev_run`.
- Tests: `tests/ci/test-KT-006-report-run-pairing.sh` (end-to-end through
  report.sh / diff.sh), `tests/ci/test-common.sh` (helpers),
  `tests/ci/test-warnings.sh` (linux-next case from the original PR).
- Docs: story, this plan, `docs/CAPABILITIES.md`, `docs/stories/INDEX.md`,
  `CHANGELOG.md`, `memory/workflows.md`.

No changes to: report dir naming, `LABEL` derivation, presets, the
`baseline` / `warnings-baseline` Makefile targets, `scripts/migrate-reports.sh`.

---

## Non-goals

- Per-label baselines (`make baseline` still pins one global symlink by name):
  separate story; it changes a user-visible target.
- Unifying `next` and `linux-next`: a preset decision, not a parsing one.

---

## Design decisions

### Parse the label anchored on the stamp, not from a list

`^(.+)-([^-]+)-(YYYY-MM-DD_HH-MM-SS)-(.+)$`: the label is whatever precedes
`-<series>-<stamp>-`. Works for every current and future `LABEL=` with no list
to keep in sync. Rejected: adding `stable-rc|next` to the case list (the
original PR's approach). It fixes today's labels and breaks the next one,
e.g. `dev`, which already has 10 runs.

### Same series first, then the label

The three stable-rc clones share one label, so "previous" must prefer the same
major.minor. A strict same-series rule would leave every new mainline
series (`7.4-rc1`) without a diff, so fall back to the newest earlier run of
the label. Rejected: making the series part of the label. It would hide the
useful 7.3-rc7 → 7.4-rc1 mainline diff.

### Time, not name order; strictly earlier

The stamp format sorts chronologically as a string. Only runs stamped
*before* the current one are candidates, so a rerun with an older `RUN_STAMP`
can't be compared against a newer run.

### No subshell per dir

The data repo holds ~1,400 run dirs. `_report_parse` sets globals instead of
being called in `$(…)`, so a whole lookup takes ~0.3 s.

---

## Breaking changes

- [x] Yes, behaviour semantics only (intended):
  - stable-rc and next runs now get `diff-prev.txt`; stable runs are diffed
    against the previous stable run instead of a stable-rc run.
  - Bare `make diff` diffs the newest run by time (was: last by name). Its
    error text changed to `No earlier '<label>' run in … to diff … against`.
  - `stable-rc-*` dirs are now their own group (the original PR kept them as
    `stable`).

---

## Rollout

- [x] `README.md`: no target or variable changed; no update needed
- [x] `memory/workflows.md`: `make diff` pairing rule
- [x] `docs/CAPABILITIES.md`: `cap.report.prev-run-pairing`
- [x] `docs/stories/INDEX.md` row → `shipped` (PR #163 merged as fb5071d)

---

## Testing commands

```sh
bash tests/ci/test-KT-006-report-run-pairing.sh   # 18/18; 12 fail on the PR's first revision
bash tests/ci/test-common.sh                      # 38/38
bash tests/ci/test-warnings.sh tests/ci/test-diff.sh tests/ci/test-report.sh
make lint && make verify-traceability
```

---

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| stable-rc run diffs against the previous run of its series | `tests/ci/test-KT-006-report-run-pairing.sh` "stable-rc run" | ✅ |
| stable run is never paired with a stable-rc run | `tests/ci/test-KT-006-report-run-pairing.sh` "stable run" | ✅ |
| next and linux-next runs pair with their own label | `tests/ci/test-KT-006-report-run-pairing.sh` "next run" / "linux-next run"; `tests/ci/test-warnings.sh` linux-next case | ✅ |
| first run of a new series falls back | `tests/ci/test-KT-006-report-run-pairing.sh` "new mainline series" | ✅ |
| first run of a label gets no diff | `tests/ci/test-KT-006-report-run-pairing.sh` "first run of a label" | ✅ |
| bare make diff pairs the newest run by time | `tests/ci/test-KT-006-report-run-pairing.sh` "diff.sh without args" (×2) | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.report.prev-run-pairing` | `tests/ci/test-KT-006-report-run-pairing.sh` + `docs/CAPABILITIES.md#cap.report.prev-run-pairing` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAPs from story §9 all appear in `docs/CAPABILITIES.md` | ✅ |
| `make verify-traceability` passes | ✅ |
| `make dev-test` passes | ✅ paths=63/71 (88%), 362s, `SEED=301372499` |
| `memory/` files updated where applicable | ✅ |

### Lens 4 — Real-data replay (post-merge, 2026-12-24)

`report_prev_run` from merged `dev` (fb5071d) replayed over every run in
`~/git/kernel-test-data/reports` (1,411 dirs). Before: stable-rc 0/409 runs
had `diff-prev.txt`, and stable runs were paired with stable-rc runs.

| Label | Runs | Paired | Via series fallback | Unpaired = first run of the label |
|---|---|---|---|---|
| `mainline` | 850 | 849 | 2 | 1 |
| `stable-rc` | 409 | 408 | 2 (first 7.2 / 7.3 run) | 1 |
| `stable` | 141 | 140 | 2 | 1 |
| `dev` | 10 | 9 | 1 | 1 |
| `next` | 1 | 0 | 0 | 1 |

CI on PR #163: `lint → programs → ci-test` pass (1m55s).

