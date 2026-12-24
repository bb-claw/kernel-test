---
id: KT-006
slug: report-run-pairing
status: in-progress    # draft → ready → in-progress → shipped
created: 2026-12-24
owner: "@bb-claw"
branch: "slob/report-label-linux-next"
plan: "docs/plans/KT-006-report-run-pairing-plan.md"
---

# KT-006 — Every run is diffed against the right previous run

For the maintainer reading `diff-prev.txt` / `warnings-diff-prev.txt` after a
run: those files are the quickest "what changed since last time" signal, and
the report only makes sense if "last time" is the previous run of the **same
kernel line**. All six clones share one reports dir
(`~/git/kernel-test-data/reports/`), named
`<label>-<series>-<YYYY-MM-DD_HH-MM-SS>-<kver>`, and the label was read back
with `${name%%-*}`. Every label with a dash broke. In the data repo on
2026-12-24:

| Label | Runs | Runs with `diff-prev.txt` | What went wrong |
|---|---|---|---|
| `stable-rc` (3 preset clones) | 409 | **0** | read back as `stable`, never equal to `LABEL=stable-rc` |
| `stable` | 141 | 127 | the newest "stable" match was a `stable-rc-*` dir (it sorts later), e.g. `v7.3.10-rc1 → v7.3.7` |
| `next` (preset) | 1 | 0 | read back as `mainline` |
| `linux-next` (auto-detect) | 0 | — | read back as `linux` → `mainline` (the case PR #163 first reported) |

The 7.1.y, 7.2.y and rolling stable-rc clones also interleave under the one
`stable-rc` label (226 / 121 / 62 runs), so fixing the label alone would diff a
7.1.y run against a 7.3.y run.

## 1. Who is the operator/user?

The maintainer, running `make all` / `make extended` in one of the six clones
and reading the auto-diff to decide what to report upstream.

## 2. When does the story fire?

At the end of every `make all` (report.sh → diff.sh + warnings.sh), and on a
bare `make diff` / `make warnings`.

## 3. What does success look like?

Every run's `diff-prev.txt` and `warnings-diff-prev.txt` name, as `Old:`, the
newest **earlier** run with the **same label**, from the **same series**
(major.minor) when one exists. No run is diffed against another label, a later
run, or another stable series while one of its own exists.

## 4. How urgent?

- [x] High (workflow blocker, significant quality loss): 3 of 6 clones have
  never had a test-regression diff; stable diffs compare the wrong kernels.

## 5. Happy path

```
cd ~/git/kernel-test-stable-rc-7.1 && make all NO_FETCH=1
# … Diff vs previous run (stable-rc-7.1-<earlier stamp>-v7.1.N-rc1):
# reports/stable-rc-7.1-<stamp>-v7.1.N+1-rc1/diff-prev.txt  Old: …stable-rc-7.1-…
```

## 6. Edge cases / failure modes

- Label containing `-` (`stable-rc`, `linux-next`) or not in a fixed list
  (`next`, `dev`, any `LABEL=`) → read back verbatim.
- First run of a new series (mainline `7.4-rc1`) → newest earlier run of the
  label (the last `7.3` run).
- First run of a label → no `diff-prev.txt`; the warnings summary says
  "no previous <label> run"; never a cross-label fallback.
- A dir whose stamp is *later* than the current run (rerun with an older
  `RUN_STAMP`) is never "previous".
- Bare `make diff`: the newest run is chosen by stamp, not by name
  (`stable-rc-…` sorts after every `mainline-…`); clear error when it has no
  predecessor.
- Old pre-label dirs (`YYYY-MM-DD_HH-MM-SS_<ver>`) still count as `mainline`.

## 7. Out of scope

- Renaming or migrating existing report dirs.
- Per-label baselines: `make baseline` / `make warnings-baseline` still pin one
  global symlink, chosen by name sort (follow-up).
- Merging `next` and `linux-next` into one comparison group. Labels compare
  verbatim; which label a clone writes is the preset's choice.
- Comparing a stable release with its own `-rc` (stable vs stable-rc). That
  would be a new, deliberate report, not the auto-diff.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: stable-rc run diffs against the previous run of its series
  Given earlier runs stable-rc-7.2 (oldest), stable-rc-7.1, stable-7.2 and a later stable-rc-7.2
  When  report.sh writes a stable-rc 7.2 run
  Then  diff-prev.txt and warnings-diff-prev.txt name the oldest stable-rc-7.2 run as Old

Scenario: stable run is never paired with a stable-rc run
  Given an earlier stable-7.2 run and a newer earlier stable-rc-7.2 run
  When  report.sh writes a stable run
  Then  both diffs name the stable-7.2 run

Scenario: next and linux-next runs pair with their own label
  Given an earlier next (or linux-next) run and a newer mainline run
  When  report.sh writes a next (or linux-next) run
  Then  diff-prev.txt names the next (or linux-next) run

Scenario: first run of a new series falls back to the label's newest run
  Given mainline 7.3-rc6 and 7.3-rc7 runs
  When  report.sh writes a mainline 7.4-rc1 run
  Then  diff-prev.txt names the 7.3-rc7 run

Scenario: first run of a label gets no diff
  Given only stable and mainline runs
  When  report.sh writes a stable-rc run
  Then  no diff-prev.txt or warnings-diff-prev.txt is written
  And   warnings-summary.txt says "no previous stable-rc run"

Scenario: bare make diff pairs the newest run by time
  Given mainline runs and newer linux-next runs
  When  lib/diff.sh runs without arguments
  Then  it diffs the two newest linux-next runs
  And   it exits non-zero naming the label when the newest run has no predecessor
```

## 9. Capabilities delivered or extended

- NEW `cap.report.prev-run-pairing` — each run is auto-diffed (tests and
  warnings) against the newest earlier run of the same label, same series first.

## References

- Plan: `docs/plans/KT-006-report-run-pairing-plan.md`
- Acceptance test: `tests/ci/test-KT-006-report-run-pairing.sh`
- Unit tests: `tests/ci/test-common.sh` (report dir helpers)
- PR: https://github.com/bb-claw/kernel-test/pull/163
- Capabilities: `docs/CAPABILITIES.md`
