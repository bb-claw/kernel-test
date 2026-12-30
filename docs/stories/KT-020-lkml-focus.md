---
id: KT-020
slug: lkml-focus
status: ready          # draft → ready → in-progress → shipped
created: 2026-12-30
owner: "@bboortz"
branch: ""
plan: "docs/plans/KT-020-lkml-focus-plan.md"
---

# KT-020 — test what the kernel lists are working on right now

For the maintainer who tests every release candidate. Our 52 VM tests check that basic features work, but they do not
follow what is being changed. This story adds tests for the five areas with the most relevant changes of the last two
weeks, one command to run them, and a way to repeat the selection.

## 1. Who is the operator/user?

The maintainer, who has just fetched a new rc or stable-rc and wants to know if the newest changes work.

## 2. When does the story fire?

A new rc or stable-rc is out: run the focus tests. Every two weeks, or after a merge window: update the top 5.

## 3. What does success look like?

`make focus` boots a kernel that can show races and memory errors, runs all VM tests including the five new ones, and
ends in the usual report. A summary in `docs/specs/lkml-focus-<date>.md` says what is tested, why and how.

## 4. How urgent?

- [ ] Critical (correctness, regression, security)
- [x] High: two io_uring bugs and one tty bug are in kernels that our reports call good
- [ ] Normal (enhancement, new feature)
- [ ] Low (nice-to-have, polish)

## 5. Happy path

```
make lkml-scan               # read-only: areas ranked by changes in the last 14 days, "no test" marked
make focus                   # build, boot with 2 CPUs, run all tests, report
make focus ARCHS=x86_64      # only one architecture
```

Exit codes as for `make all`: 0 = pass, 1 = test failure, 2 = build or infrastructure error.

## 6. Edge cases / failure modes

- The kernel does not have the feature yet (pidfd calls before 7.5) → `skip:` with the reason.
- The bug is known and this version has no fix yet → `known:` with a link, the test still passes. As soon as the
  version should have the fix, the same result is a failure.
- Only one CPU → the race checks print `skip:`, never `ok:`.
- KASAN or the lock checker reports something → the run fails, also if every check returned the right result.
- `make lkml-scan` without a mail folder → says which variable to set, exit code 2.
- The newest mail is older than two days → warning, the ranking may be incomplete.

## 7. Out of scope

- Choosing the top 5 or writing tests automatically. The scan counts; a person or Claude decides.
- Sending mail, or changing, moving or marking mails as read.
- Subscribing to more lists, and querying lore.kernel.org.
- The complete kernel selftests, file systems on disk, KVM, real hardware.
- Fixing the bugs found. That is patch work in `~/git/linux-dev`.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: the five areas are tested
  Given a kernel built with the focus profile
  When  make focus runs
  Then  the results of 510 to 550 are in the report
  And   none of them is skipped completely on x86_64

Scenario: a check finds the bug it was written for
  Given a kernel with the bug and a kernel with the fix
  When  the check runs on both
  Then  it reports the bug on the first and "ok" on the second

Scenario: a known bug does not hide a regression
  Given a check whose bug is fixed in version X
  When  it finds the bug on a version before X
  Then  it prints "known:" and the test passes
  And   on X or later it prints "FAIL:" and the test fails

Scenario: races need two CPUs
  Given a VM with one CPU
  When  the tty and perf checks run
  Then  they print "skip:" and not "ok:"

Scenario: a memory error fails the run
  Given a kernel log with a KASAN or lock checker report
  When  the results are evaluated
  Then  the run fails

Scenario: the lists are ranked without touching the mail
  Given a mail folder with mails about several areas
  When  make lkml-scan runs
  Then  it lists the areas by number of different patches and marks areas without a test
  And   no file in the mail folder has changed

Scenario: existing profiles stay as they are
  Given the profiles from before this story
  When  make all runs
  Then  their kernel config and number of CPUs are unchanged
```

## 9. Capabilities delivered or extended

Added to `docs/CAPABILITIES.md` together with their tests:

- NEW `cap.vm-tests.focus` — tests for the areas the kernel lists are working on, on a kernel that shows races and memory errors
- NEW `cap.dev-cycle.lkml-scan` — ranks kernel areas by recent list traffic, read-only

## References

- Summary: `docs/specs/lkml-focus-2026-12-30.md`
- Plan: `docs/plans/KT-020-lkml-focus-plan.md`
- Acceptance test: `tests/ci/test-KT-020-lkml-focus.sh` (written with the implementation)
