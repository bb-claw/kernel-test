---
id: KT-012
slug: bisect-initramfs
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-012-bisect-initramfs"
plan: "docs/plans/KT-012-bisect-initramfs-plan.md"
---

# KT-012 — make bisect and make kconfig-build work again

For the maintainer who wants to know which option breaks a random config. Since
2026-08-08 `make bisect` rejected every boot failure with "Baseline already fails", and
`make kconfig-build` stopped before the first kernel.

## 1. Who is the operator/user?

The maintainer, looking for the cause of a failing `rand500config` run.

## 2. When does the story fire?

On `make bisect CONFIG_FILE=…` and `make kconfig-build SUBSYSTEM=…`.

## 3. What does success look like?

- `make bisect` names the responsible option and archives a minimal config.
- `make kconfig-build` boots a kernel for every option.
- When the harness itself fails, the message says so and does not blame the kernel.

## 4. How urgent?

- [x] Important (regression): both tools were unusable.

## 5. Happy path

```
make bisect CONFIG_FILE=~/git/kernel-test-data/configs/archive_failed/kconfig-rand500config-….config
# === Bisect Result ===
# Responsible option:  CONFIG_X86_NATIVE_CPU=y
```

## 6. Edge cases / failure modes

- Initramfs cannot be built → stop, name the log.
- Baseline or archived config does not compile → stop; not counted as a healthy boot.
- `TEST_FAIL` or `KUNIT_FAIL` config → refused at once: bisect does not check test results.
- `BUILD_FAIL` config → bisected without an initramfs, as before.

## 7. Out of scope

- Bisecting test failures.
- Resuming an interrupted bisect: every run starts a new directory.
- An absolute `BUILD_DIR` for the other make targets.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: bisect finds the option that breaks the boot
  Given an archived config with one option that breaks the boot
  When  make bisect runs
  Then  it names that option
  And   the minimal config is archived in the data repo

Scenario: a missing initramfs is not a kernel bug
  Given the initramfs cannot be built
  When  make bisect or make kconfig-build runs
  Then  it stops and says so

Scenario: a kernel that does not compile is not a healthy boot
  Given a baseline or archived config that does not build
  When  a boot failure is bisected
  Then  it stops and says so, and does not report the bug as fixed

Scenario: unsupported failure types are refused
  Given a TEST_FAIL or KUNIT_FAIL config
  When  make bisect runs
  Then  it stops before the first build and lists the supported types

Scenario: kconfig-build boots every option
  Given a subsystem with two options and two architectures
  When  make kconfig-build runs
  Then  every kernel boots with its own initramfs

Scenario: callers and initramfs.sh stay in step
  Given a script that calls lib/initramfs.sh with only one argument
  When  make ci-test runs
  Then  it fails and names the line
```

## 9. Capabilities delivered or extended

- NEW `cap.config.bisect` — find the option that breaks a config.

## References

- Plan: `docs/plans/KT-012-bisect-initramfs-plan.md`
- Acceptance test: `tests/ci/test-KT-012-bisect-initramfs.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/178
- Capabilities: `docs/CAPABILITIES.md`
