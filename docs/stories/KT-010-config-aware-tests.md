---
id: KT-010
slug: config-aware-tests
status: shipped        # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-010-config-aware-tests"
plan: "docs/plans/KT-010-config-aware-tests-plan.md"
---

# KT-010 — VM tests do not fail on healthy kernels with a valid config

For the maintainer who has to decide whether a red run is a kernel bug. Three
tests assumed something that random configs may turn off, and blamed the kernel:
`490_bpf`, `350_ns-time` and `400_perf-events`. Between 2026-10-24 and
2026-12-24 they caused 55 test failures (25, 16 and 14).

## 1. Who is the operator/user?

The maintainer, reading the hetzner-staging report and looking for real
regressions.

## 2. When does the story fire?

When a random or tiny config is booted by `make full`, `make ns-full` or
`make extended`.

## 3. What does success look like?

The three tests pass or print a visible skip on kernels where only the config
differs, and still fail when the feature itself is broken.

## 4. How urgent?

- [x] High (workflow blocker, significant quality loss): false failures turn
  most full runs red and hide real ones.

## 5. Happy path

```
make replay CONFIG_FILE=<archived rand500config with CONFIG_NET=n>
# skip: CONFIG_NET=n: no BPF socket filter type
# < TEST PASS: 490_bpf
```

## 6. Edge cases / failure modes

- `bpf()` returns EINVAL although networking exists → still a failure.
- i386 kernel without `clock_gettime64` (before 5.1) → falls back to the old syscall.
- The clock syscall fails for another reason → still a failure.
- The scheduler clock only moves on timer ticks → the perf helper waits for one.
- The perf counter never moves → failure after a fixed limit, no endless loop.

## 7. Out of scope

- Random configs that cannot boot in QEMU (`BUILTIN_DTB`, `X86_NATIVE_CPU`,
  torture tests).
- Real kernel bugs found by random configs.
- Tests that pass without testing anything (KT-009).

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: BPF test skips without networking
  Given a kernel with CONFIG_NET=n
  When  490_bpf runs
  Then  it prints "skip: CONFIG_NET=n" and passes

Scenario: a broken BPF verifier is still reported
  Given a kernel with networking
  When  bpf() rejects the program with EINVAL
  Then  490_bpf fails

Scenario: time namespace test works without the time32 syscall
  Given an i386 kernel with CONFIG_COMPAT_32BIT_TIME=n
  When  350_ns-time runs
  Then  it reads the clock with clock_gettime64 and passes

Scenario: kernels without clock_gettime64 still work
  Given a kernel where clock_gettime64 returns ENOSYS
  When  350_ns-time runs
  Then  it falls back to clock_gettime

Scenario: perf test waits for a coarse clock
  Given a TASK_CLOCK that only moves on timer ticks
  When  400_perf-events runs
  Then  it burns CPU until the counter moves and passes

Scenario: a dead perf counter is still reported
  Given a TASK_CLOCK that never moves
  When  400_perf-events runs
  Then  it stops at a fixed limit and fails
```

## 9. Capabilities delivered or extended

- NEW `cap.vm-tests.config-aware` — the bpf, ns-time and perf tests tell a
  missing config option from a broken feature.

## References

- Plan: `docs/plans/KT-010-config-aware-tests-plan.md`
- Acceptance test: `tests/ci/test-KT-010-config-aware-tests.sh`
- Related: KT-009 (silent tests)
- PR: https://github.com/bb-claw/kernel-test/pull/174
- Capabilities: `docs/CAPABILITIES.md`
