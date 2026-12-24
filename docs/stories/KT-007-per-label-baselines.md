---
id: KT-007
slug: per-label-baselines
status: in-progress    # draft → ready → in-progress → shipped
created: 2026-12-24
owner: "@bb-claw"
branch: "feat/KT-007-per-label-baselines"
plan: "docs/plans/KT-007-per-label-baselines-plan.md"
---

# KT-007 — Per-label baselines: `make baseline` pins `reports/baseline-<label>`

This is for the maintainer who pins a known-good reference run with
`make baseline` / `make warnings-baseline` and then reads `diff-baseline.txt` /
`warnings-diff-baseline.txt` after every run. Today both targets pin **the
last dir by name** into **one global** `reports/baseline` link. All six clones
write into one reports dir, and `stable-rc-…` sorts after `mainline-…`,
`next-…` and `stable-7…`, so running `make baseline` in the mainline clone
pins a stable-rc run. `report.sh` and `warnings.sh` then diff every run of
every label against that one link. KT-006 fixed "previous run"; this story
does the same for "baseline". It was found as the follow-up to PR #163.

## 1. Who is the operator/user?

The maintainer, juggling the mainline, stable, three stable-rc and next clones
on one host, who wants a fixed reference per kernel line ("v7.3.0 was good,
compare every 7.3.y-rc against it").

## 2. When does the story fire?

On `make baseline` / `make warnings-baseline` in any clone, and on every
`make all` (report.sh → diff vs baseline, warnings.sh → warnings vs baseline).

## 3. What does success look like?

- `make baseline` in a clone pins that clone's newest run (by time) as
  `reports/baseline-<label>`, where the label is the one report.sh files that
  clone's runs under. Other labels' pins are untouched.
- A run's `diff-baseline.txt` / `warnings-diff-baseline.txt` are written only
  against a pin of its **own** label, never another label's.

## 4. How urgent?

- [x] Normal: no baseline links exist on bb-82jq today, so nobody is
  getting wrong diffs right now. The first `make baseline` anyone runs would
  start producing them, though.

## 5. Happy path

```
cd ~/git/kernel-test-stable-rc && make baseline
# INFO  [baseline] Pinned: stable-rc-7.3-…-v7.3.11-rc1 → …/reports/baseline-stable-rc
cd ~/git/kernel-test && make baseline
# INFO  [baseline] Pinned: mainline-7.4-…-v7.4-rc3 → …/reports/baseline-mainline
make baseline RUN=stable-rc-7.1-2026-08-07_15-16-37-v7.1.8-rc1 BASELINE_SERIES=1
# INFO  [baseline] Pinned: stable-rc-7.1-… → …/reports/baseline-stable-rc-7.1
```

## 6. Edge cases / failure modes

- The pinned stable-rc-7.1 / -7.2 clones share the label `stable-rc`:
  `BASELINE_SERIES=1` pins `baseline-stable-rc-<series>`, which beats the
  label-wide pin for runs of that series. Other series keep using the
  label pin.
- No runs of the clone's label yet → exit 1 naming the label and suggesting
  `RUN=`.
- `RUN=` that isn't a run dir directly inside `REPORT_DIR` → exit 1.
- A legacy global `reports/baseline` / `warnings-baseline` link (from before
  KT-007) → still used, but only for runs of the label it points at, and only
  when that label has no pin of its own. `make baseline` warns that it exists.
- A baseline that *is* the current run → no self-diff.
- Baseline links must never be read as runs: `diff.sh`, prev-run pairing
  (KT-006) and `config-archive.sh` skip them.

## 7. Out of scope

- An unpin target: `rm reports/baseline-<label>` is enough.
- A target that lists the pins: `ls -l reports/ | grep baseline` is enough.
- Migrating legacy global links automatically. None exist on bb-82jq; the
  same-label rule keeps any left on another host safe.
- Committing baseline links to the data repo. They stay host-local, as before.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: make baseline pins the clone's own label
  Given stable-rc 7.1 and 7.3 runs, a newer mainline run and a stable run
  When  make baseline runs with LABEL=stable-rc
  Then  reports/baseline-stable-rc points at the newest stable-rc run
  And   no global reports/baseline link is written
  And   a later make baseline with LABEL=mainline leaves baseline-stable-rc untouched

Scenario: RUN= and BASELINE_SERIES=1
  Given stable-rc 7.1 and 7.3 runs
  When  make warnings-baseline RUN=<the 7.1 run> BASELINE_SERIES=1 runs
  Then  reports/warnings-baseline-stable-rc-7.1 points at it

Scenario: clear errors
  Given only a mainline run
  When  make baseline runs with LABEL=stable-rc
  Then  it exits 1 naming 'stable-rc'

Scenario: a run diffs only against its own label's pin
  Given baseline-stable-rc and baseline-mainline pins
  When  report.sh writes a stable-rc run
  Then  diff-baseline.txt and warnings-diff-baseline.txt name the stable-rc pin

Scenario: series pin beats label pin; label pin covers other series
  Given baseline-stable-rc → a 7.3 run and baseline-stable-rc-7.1 → a 7.1 run
  When  report.sh writes a 7.1 run, then a 7.2 run
  Then  the 7.1 run diffs against the 7.1 pin and the 7.2 run against the label pin

Scenario: no pin for the label → no baseline diff
  Given only stable-rc pins
  When  report.sh writes a mainline run
  Then  no diff-baseline.txt or warnings-diff-baseline.txt is written

Scenario: legacy global link is honoured for its own label only
  Given reports/baseline → a stable-rc run
  When  report.sh writes a mainline run and then a stable-rc run
  Then  only the stable-rc run gets diff-baseline.txt
  And   a baseline-stable-rc pin wins over the legacy link

Scenario: baseline links are not runs
  Given baseline-<label> links next to real runs
  When  diff.sh (no args) and config-archive.sh run
  Then  neither treats a link as a run
```

## 9. Capabilities delivered or extended

- NEW `cap.report.per-label-baseline` — `make baseline` / `make warnings-baseline`
  pin per label (optionally per series), and each run diffs only against its own
  label's pin.

## References

- Plan: `docs/plans/KT-007-per-label-baselines-plan.md`
- Acceptance test: `tests/ci/test-KT-007-per-label-baselines.sh`
- Predecessor: KT-006 (`docs/stories/KT-006-report-run-pairing.md`), PR #163
- Capabilities: `docs/CAPABILITIES.md`
