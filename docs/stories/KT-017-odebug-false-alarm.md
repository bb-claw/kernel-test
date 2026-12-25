---
id: KT-017
slug: odebug-false-alarm
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-017-odebug-false-alarm"
plan: "docs/plans/KT-017-odebug-false-alarm-plan.md"
---

# KT-017 — a passed ODEBUG selftest is not a kernel bug

For the maintainer whose run turns red because the kernel reports a success.

## 1. Who is the operator/user?

The maintainer reading a test report.

## 2. When does the story fire?

When a random config picks `DEBUG_OBJECTS_SELFTEST`. The kernel then logs
`ODEBUG: selftest passed`.

## 3. What does success look like?

That kernel passes. Kernels with a real bug in the log still fail.

## 4. How urgent?

- [x] Important: it made at least three server runs red (2026-10-13, 12-19, 12-25).

## 5. Happy path

```
make extended
# rand500config with DEBUG_OBJECTS_SELFTEST=y: 52/52
```

## 6. Edge cases / failure modes

- Real `ODEBUG:` errors → still a failure. They only failed by accident before.
- Words such as `K1212_DEBUG:` → ignored.

## 7. Out of scope

- Failing on `WARNING:` lines.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: a passed selftest is no bug
  Given a kernel log with "ODEBUG: selftest passed"
  When  the log checks run
  Then  they pass

Scenario: real bugs still fail
  Given a kernel log with a "BUG:" line or an "ODEBUG:" error
  When  the log checks run
  Then  they fail and show the line
```

## 9. Capabilities delivered or extended

- NEW `cap.vm-tests.log-bug-detection` — the log checks tell real bugs from similar words.

## References

- Plan: `docs/plans/KT-017-odebug-false-alarm-plan.md`
- Acceptance test: `tests/ci/test-KT-017-odebug-false-alarm.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/194
- Capabilities: `docs/CAPABILITIES.md`
