---
id: KT-009
slug: toybox-silent-tests
status: shipped        # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-009-toybox-silent-tests"
plan: "docs/plans/KT-009-toybox-silent-tests-plan.md"
---

# KT-009 — VM tests really test something under Toybox sh

For the maintainer who reads "52/52 passed" as "signals, setns and the kernel
log were checked". Five tests used shell features that Toybox 0.8.14 `sh` does
not have, and passed or skipped without testing: `160_signal`, `360_ns-setns`,
`130_fork-exec`, `030_check-dmesg` and `090_check-clocksource`. The last two
skipped themselves in about 10,000 VM runs since July 2026.

## 1. Who is the operator/user?

The maintainer, deciding from the report whether an -rc kernel is good.

## 2. When does the story fire?

On every VM boot: `make all`, `make smoke`, `make extended`, and the
hetzner-staging pipelines.

## 3. What does success look like?

- `160_signal` prints the exit status that proves which signal arrived (143, 137, 138).
- `030_check-dmesg` prints `ok: no kernel BUG`, or fails on a BUG or Oops.
- `360_ns-setns` prints `entered foreign UTS namespace`.
- `make ci-test` fails if a VM test uses `$!`, `! function` or `command -v`.

## 4. How urgent?

- [x] Critical (correctness, regression, security): tests report success for
  things they never checked.

## 5. Happy path

```
make all NO_FETCH=1 CONFIGS=defconfig ARCHS=x86_64
# dmesg-defconfig-x86_64.txt:
#   ok: SIGTERM terminates background process (status 143)
#   ok: no kernel BUG
#   ok: setns: entered foreign UTS namespace via ns-uts setns
```

## 6. Edge cases / failure modes

- `sleep` does not work (i386 with `COMPAT_32BIT_TIME=n`, e.g. tinyconfig) → the
  signal tests and the foreign-namespace check are a visible skip.
- Kernel log above 64 KB → scanned from a file; a shell pipe would deadlock (KT-001).
- `dmesg` missing or empty (`CONFIG_PRINTK=n`) → visible skip.
- Small ring buffer has wrapped → missing version line is a skip, not a failure.
- riscv prints `Oops [#1]` without a colon → still detected.
- Kernel without namespaces → `360_ns-setns` skips as before.

## 7. Out of scope

- Moving to Toybox 0.8.15. This removes the KT-001 blocker, but needs its own run.
- Failing on kernel WARNINGs; they stay `info`.
- Tests that fail on valid configs (KT-010).

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: signals are delivered and verified
  Given a sleeping background process
  When  160_signal sends TERM, KILL and USR1
  Then  the process exits with status 143, 137 and 138

Scenario: an undelivered signal fails the test
  Given a target that exits by itself
  When  160_signal checks its status
  Then  the test fails and names the status

Scenario: background child exit status is checked
  Given a background child that exits with 7
  When  130_fork-exec reads its status
  Then  the test passes only for status 7

Scenario: the kernel log is really scanned
  Given a kernel log with a BUG, an x86 Oops or a riscv Oops
  When  030_check-dmesg runs
  Then  the test fails
  And   a clean log prints "ok: no kernel BUG" instead of a skip

Scenario: a large kernel log does not hang
  Given a kernel log above 64 KB
  When  030_check-dmesg runs
  Then  it finishes

Scenario: the clocksource is found
  Given no clocksource in sysfs
  When  090_check-clocksource runs
  Then  it reads the clocksource from the kernel log, and fails if there is none

Scenario: a foreign namespace is entered
  Given a background process in its own UTS namespace
  When  360_ns-setns runs on a kernel with namespaces
  Then  it enters that namespace and prints "entered foreign UTS namespace"

Scenario: a kernel without a working sleep is not blamed
  Given an i386 kernel with CONFIG_COMPAT_32BIT_TIME=n
  When  130_fork-exec, 160_signal and 360_ns-setns run
  Then  checks that need sleep are a visible skip and the tests pass

Scenario: unsafe shell features stay out
  Given a VM test that uses $!, "! function" or "command -v"
  When  make ci-test runs
  Then  test-toybox-pitfalls.sh fails and names the script
```

## 9. Capabilities delivered or extended

- NEW `cap.vm-tests.toybox-safe` — VM tests use only shell features that work in
  the pinned Toybox, so a pass means the check ran.

## References

- Plan: `docs/plans/KT-009-toybox-silent-tests-plan.md`
- Acceptance test: `tests/ci/test-KT-009-toybox-silent-tests.sh`
- Static bans: `tests/ci/test-toybox-pitfalls.sh`, removed by KT-011: BusyBox has none of these shell bugs
- Related: KT-001 (Toybox 0.8.15 revert), KT-010 (config-aware tests)
- PR: https://github.com/bb-claw/kernel-test/pull/173
- Capabilities: `docs/CAPABILITIES.md`
