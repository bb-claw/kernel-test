# KT-014 — bootable-random-configs: plan

**Story**: [`docs/stories/KT-014-bootable-random-configs.md`](../stories/KT-014-bootable-random-configs.md)
**Branch**: `fix/KT-014-bootable-random-configs`
**Status**: shipped

## Situation

The build host has no `/dev/kvm`, so QEMU emulates its default CPU, which has only the
oldest x86 features. Kernels built for a newer CPU die there on the first instruction it
does not know, before any output. On hosts with KVM most of them boot, which hid the cause.

## Evidence

Archived random configs of all runs since 7.1, both hosts:

| Option | Architecture | Boot failed | Cause |
|---|---|---|---|
| `DEBUG_TEST_DRIVER_REMOVE` | x86_64, i386 | 41 of 41 | serial console is lost (kernel bug) |
| `REED_SOLOMON_TEST` | i386, arm64 | 8 of 8 | self-test runs for minutes |
| `RCU_REF_SCALE_TEST`, `RCU_SCALE_TEST` | all | 32 powered off before the tests ended | benchmark calls `kernel_power_off()` |
| `MATOM` | i386 | 6 of 6 | CPU features |
| `BUILTIN_DTB` | riscv | 5 of 5 | no device tree |
| `32BIT` | riscv | 3 of 3 | 64-bit QEMU |
| `X86_NATIVE_CPU` | x86_64 | 23 of 126 | CPU features, only without KVM |

Test boots of `tinyconfig` plus one option, 7.4-rc5:

| Kernel | Before | After |
|---|---|---|
| `X86_NATIVE_CPU`, no KVM | dead after 1 s, no output | 52/52 |
| `MATOM`, no KVM | silent | 52/52 |
| `MATOM`, KVM | silent | 52/52 |
| unchanged x86_64 and i386, KVM and no KVM | 52/52 | 52/52 |
| `REED_SOLOMON_TEST`, i386, KVM | 52/52 after 294 s | excluded |
| `DEBUG_TEST_DRIVER_REMOVE`, x86_64 and i386 | no test runs | excluded |
| `RCU_REF_SCALE_TEST` / `RCU_SCALE_TEST`, i386 | "Power down" after 10 s, 17 tests done | excluded |
| riscv 32-bit; riscv `BUILTIN_DTB` | silent (control: 52/52) | excluded |

## Design decisions

- **`-cpu max` instead of excluding CPU options.** One flag, and those kernels stay tested.
  With KVM it means the host CPU, without KVM everything QEMU can emulate.
- **Exclusions go into the existing `rand500config` fragments.** They are applied after
  sampling, so they win. `make bisect` adds its options after them, and `make replay` does
  not use them, so archived configs behave as before.
- **An exclusion needs proof and a reason next to it.** Options that trigger real bugs stay:
  the Super-I/O sensors, `RISCV_ISA_SV57`, `BPF_JIT`, riscv `KVM`.
- **`DEBUG_TEST_DRIVER_REMOVE` is the one compromise.** It is a kernel bug, but on x86 it
  hides everything else. arm64 and riscv keep the option.

## Scope

- `lib/vm.sh`, `configs/rand500config*.config`
- `tests/ci/test-KT-014-bootable-random-configs.sh`, docs

## Non-goals

- `SCF_TORTURE_TEST`: most kernels with it boot, it passes 52/52 in a test boot, and no
  archived kernel was powered off by it alone.

## Breaking changes

- [x] x86 VMs show more CPU features. Tests that depend on `/proc/cpuinfo` may see new flags.

## Rollout

- [x] `README.md`: no change needed (no target or variable changed)
- [x] `memory/config-profiles.md`, `memory/project.md`, `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #186 merged as fc8e130)

## Testing commands

```sh
bash tests/ci/test-KT-014-bootable-random-configs.sh
make all NO_FETCH=1 CONFIGS="rand500config rand500nsconfig"
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| a kernel built for the host CPU boots | `tests/ci/test-KT-014-bootable-random-configs.sh` "x86 VMs get a full CPU" | ✅ |
| options that cannot pass are not picked | `tests/ci/test-KT-014-bootable-random-configs.sh` "options that cannot pass in our VMs" | ✅ |
| options that find real bugs stay in | `tests/ci/test-KT-014-bootable-random-configs.sh` "options that find real bugs stay in" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.config.random-bootable` | `tests/ci/test-KT-014-bootable-random-configs.sh` + `docs/CAPABILITIES.md#cap.config.random-bootable` | ✅ |

### Lens 3 — Real run under build host conditions

Debian 12 container, GCC 12, no `/dev/kvm`, kernel 7.3.11-rc1, 2026-12-25. Archived configs of
two kernels that never booted on the build host, run with `make replay`:

| Config | On the build host | Now |
|---|---|---|
| `rand500config` x86_64, `X86_NATIVE_CPU` (run of 2026-12-21) | no output | ✅ 52/52 |
| `rand500nsconfig` i386, `MATOM` (run of 2026-12-19, 7.3.10) | silent until timeout | ✅ 52/52 |

`X86_NATIVE_CPU` compiled for a Ryzen 5800H here, not for the EPYC CPU of the build host.
Results of fresh random configs are in the PR description.

`make all NO_FETCH=1 CONFIGS=tinyconfig` with KVM: 4 of 4 kernels 52/52.
