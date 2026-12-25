---
id: KT-015
slug: riscv-cfi-lld
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-015-riscv-cfi-lld"
plan: "docs/plans/KT-015-riscv-cfi-lld-plan.md"
---

# KT-015 — riscv builds with LLD and GCC 16

For the maintainer whose `make ns-smoke` fails on riscv with a recent compiler, and who
then reads the wrong linker in the report.

## 1. Who is the operator/user?

The maintainer testing kernels on a machine with GCC 16.

## 2. When does the story fire?

On every riscv build whose config leaves `RISCV_USER_CFI` on, and on every report.

## 3. What does success look like?

- riscv kernels build with `ld.lld` and boot.
- The report names the linker that built its kernels.

## 4. How urgent?

- [x] Important: such a run cannot be green on that machine.

## 5. Happy path

```
make ns-smoke
# kunitnsconfig riscv: PASS 52/52
```

## 6. Edge cases / failure modes

- The kernel is fixed → the option stays on again, without a change here.
- Older compiler → the option does not exist, nothing changes.
- `USE_LLD=0` → the option is left alone.
- `make replay` → uses the archived config unchanged.
- No `llvm-objcopy` → arm64 and riscv use BFD, and are recorded that way.

## 7. Out of scope

- Fixing the kernel.
- The hang with BFD: with GCC 16 and binutils 2.47 the kernel stops after starting `/init`.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: a kernel with the bug builds
  Given a kernel that passes a compiler flag to the linker
  When  it is built for riscv with LLD
  Then  RISCV_USER_CFI is off

Scenario: a fixed kernel is tested completely
  Given a kernel without that bug
  When  it is built for riscv with LLD
  Then  RISCV_USER_CFI is left alone

Scenario: the report names the right linker
  Given a build folder with kernels from other runs
  When  a report is written
  Then  it lists only the linkers of its own kernels
```

## 9. Capabilities delivered or extended

- NEW `cap.build.linker` — LLD where it works, and a report that names the real linker.

## References

- Plan: `docs/plans/KT-015-riscv-cfi-lld-plan.md`
- Acceptance test: `tests/ci/test-KT-015-riscv-cfi-lld.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/190
- Capabilities: `docs/CAPABILITIES.md`
