---
id: KT-019
slug: patch-rc-check
status: shipped          # draft → ready → in-progress → shipped
created: 2026-12-28
owner: "@bb-claw"
branch: "feat/KT-019-patch-rc-check"
plan: "docs/plans/KT-019-patch-rc-check-plan.md"
---

# KT-019 — check own kernel patches on three stable-rc releases before sending

For the maintainer who has kernel patches ready but hesitates to send them, because they were
tested on few releases and mostly on mainline. One command checks every waiting patch on the newest
stable-rc and says how many good rcs are still missing.

## 1. Who is the operator/user?

The maintainer with finished patches in `~/git/linux-dev`, deciding whether a patch can be sent.

## 2. When does the story fire?

A new stable-rc is out, and the maintainer runs `make patch-rc`. Also whenever someone, person or
AI assistant, is about to prepare a patch for sending.

## 3. What does success look like?

`make patch-rc-status` shows for each patch "x of 3 good rcs" and "ready" or "needs y more".
An rc is **good** for a patch when all of this was seen on it:

1. the bug occurs without the patch,
2. the bug is gone with the patch,
3. the patched kernel passes the VM tests on the architectures set for this patch.

## 4. How urgent?

- [x] High (workflow blocker): finished patches are waiting for this evidence.

## 5. Happy path

```
make patch-rc                    # fetch the newest stable-rc, check all waiting patches
make patch-rc TOPIC=vdso-memcpy-os   # only this one
make patch-rc-status             # read-only
  vdso-memcpy-os   1 of 3 good rcs   NOT READY, needs 2 more   7.3.11-rc1 good
  sv57             0 of 3 good rcs   NOT READY, needs 3 more   7.3.11-rc1 not affected
```

Exit code 0 when all checks ran, also if a patch is not ready. 1 when a patch failed, 2 when
something could not be tested.

## 6. Edge cases / failure modes

- The rc does not have the bug → "not affected", not counted. SV57 waits for 7.4.y.
- The bug is there but the patch does not apply → "needs backport", not counted.
- Build tools, QEMU or the reproducer break → "not tested", never "good" and never "failed".
- The VM tests also fail without the patch → "rc broken", not counted, not blamed on the patch.
- The patch changes, or an rc fails → earlier good rcs stay counted. The status shows how many of them
  belong to an older version of the code, and the last failure stays visible.
- `-rc1` and `-rc2` of the same version → count once.
- The rc is already released → can still be checked until the next rc replaces it on the branch.
- The same rc again → skipped if nothing changed; `FORCE=1` repeats it. A new result replaces the old one,
  except that "not tested" never replaces a real result. The count does not grow.
- A new series without an rc yet → the series before it is used.

## 7. Out of scope

- Sending mail, or stopping `git send-email`. The command only informs.
- Test replies for other people's patches and backport requests. They may go out after one good
  check, because they lose value while waiting.
- A timer or a run on hetzner-staging (possible later).
- Real hardware, longterm series, and the full matrix of profiles and compilers.
- Changing a patch so that it applies to an older series.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: a good rc is counted
  Given a waiting patch with 1 good rc
  When  make patch-rc finds the bug without the patch, no bug with it, and the VM tests pass
  Then  the status shows "2 of 3 good rcs" and "needs 1 more"

Scenario: ready after three good rcs
  Given a waiting patch with good results for three different stable versions
  When  make patch-rc-status runs
  Then  it shows "3 of 3 good rcs" and "READY"

Scenario: an rc without the bug does not count
  Given the reproducer finds no bug on the unpatched rc
  When  make patch-rc runs
  Then  the result is "not affected" and the count stays the same

Scenario: a broken test is not a result
  Given the reproducer ends without a clear answer, or the unpatched kernel fails the same VM tests
  When  make patch-rc runs
  Then  the rc is not counted and the patch is not reported as failed

Scenario: nothing resets the count
  Given a patch with 2 good rcs
  When  its code changes or a later rc fails
  Then  the status still shows 2 good rcs
  And   it says how many belong to older code and which rc failed

Scenario: results are kept and ready for the mail
  Given a finished check
  When  make patch-rc ends
  Then  result and logs are committed in the data repo, without the patch or the mail text
  And   the patch notes contain a result table for the mail

Scenario: other test results stay untouched
  Given the kernel-test clones, kernel trees, reports and the shared ccache
  When  make patch-rc runs
  Then  none of them changes
```

## 9. Capabilities delivered or extended

- NEW `cap.patch.rc-check` — checks own kernel patches on stable-rc releases and counts good rcs.

## References

- Plan: `docs/plans/KT-019-patch-rc-check-plan.md`
- Acceptance test: `tests/ci/test-KT-019-patch-rc-check.sh`
- Rules for patches: `memory/patch-workflow.md`
