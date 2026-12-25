---
id: KT-016
slug: riscv-kunit-suites
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-016-riscv-kunit-suites"
plan: "docs/plans/KT-016-riscv-kunit-suites-plan.md"
---

# KT-016 — every KUnit suite we ask for runs

For the maintainer who reads `kunit:29/29` for riscv and takes it for full coverage, while
the other architectures run about 260 tests.

## 1. Who is the operator/user?

The maintainer reading a report with `kunitconfig` or `kunitnsconfig`.

## 2. When does the story fire?

On every run with a `kunit*` profile.

## 3. What does success look like?

- riscv runs the same core suites as the other architectures.
- A suite that is missing from a kernel is named in the report.

## 4. How urgent?

- [x] Important: a missing test looks like a passed one.

## 5. Happy path

```
make smoke
# kunitconfig: about the same number of KUnit tests on all four architectures
```

## 6. Edge cases / failure modes

- A new kernel renames or drops a suite → the build goes on, the report names the suite.
- Randomly picked extra suites of `kunitrandconfig` → not checked, only its core suites.
- `make replay` → not checked, it uses the archived config.

## 7. Out of scope

- Adding suites beyond the ones requested today.
- Failing the run because of a missing suite.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: riscv runs the core suites
  Given a defconfig that switches the runtime testing menu off
  When  a kunit profile is configured
  Then  the menu is on and the suites are built in

Scenario: a missing suite is visible
  Given a kernel without a suite the profile asks for
  When  it is built and a report is written
  Then  the build log and the report name the suite

Scenario: no false alarm
  Given a kernel with all requested suites, or another profile
  When  it is built
  Then  nothing is reported
```

## 9. Capabilities delivered or extended

- NEW `cap.build.kunit-suites` — requested KUnit suites run, or the report says which do not.

## References

- Plan: `docs/plans/KT-016-riscv-kunit-suites-plan.md`
- Acceptance test: `tests/ci/test-KT-016-riscv-kunit-suites.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/192
- Capabilities: `docs/CAPABILITIES.md`
