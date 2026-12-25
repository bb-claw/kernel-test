# KT-010 — config-aware-tests: plan

**Story**: [`docs/stories/KT-010-config-aware-tests.md`](../stories/KT-010-config-aware-tests.md)
**Branch**: `fix/KT-010-config-aware-tests`
**Status**: shipped

## Situation

Three VM tests fail on healthy kernels because a random config lacks something the test
assumes. Between 2026-10-24 and 2026-12-24 they caused 55 test failures.

## Problems to solve

1. **`490_bpf`** loads a socket filter. With `CONFIG_NET=n` that program type does not exist
   and `bpf()` returns EINVAL. 60 of 63 archived failures have `NET=n`.
2. **`350_ns-time`** uses the time32 `clock_gettime` syscall on i386, which is missing with
   `CONFIG_COMPAT_32BIT_TIME=n`. Regression from 4faa67a (vDSO bypass for riscv).
3. **`400_perf-events`** burns a fixed short loop. If the scheduler clock only advances on
   ticks, the loop can end within one tick and read 0.

## Goals

1. `490_bpf` skips with `CONFIG_NET=n` and still fails on a broken verifier.
2. `350_ns-time` works on i386 without the time32 syscall, and without `clock_gettime64`.
3. `400_perf-events` waits for a coarse clock and still fails on a dead counter.

## Scope

- `tests/programs/syscall-tests/syscall-tests.c`: `test_bpf()`
- `tests/ns/ns-time.c`: `raw_monotonic_sec()`
- `tests/programs/perf-event/perf-event.c`: loop until the counter moves
- `tests/ci/test-KT-010-config-aware-tests.sh`: runs the helpers with faked syscalls
- `tests/ci/test-ns-time-fix.sh`, `memory/test-inventory.md`

No changes to: `lib/`, `configs/`, the VM shell scripts.

## Design decisions

- **`490_bpf`**: skip only if EINVAL *and* `socket()` returns ENOSYS. Any other EINVAL is
  still a failure, so a broken verifier is not hidden.
- **`350_ns-time`**: try `clock_gettime64` first, fall back to `clock_gettime`. Still a raw
  syscall, so the riscv vDSO workaround stays.
- **`400_perf-events`**: loop until the counter moves, with an upper limit. Checking for
  `HIGH_RES_TIMERS` instead was rejected: 4 of 32 failures had it enabled.

## Non-goals

- Excluding options from random configs that cannot boot in QEMU (`BUILTIN_DTB`,
  `X86_NATIVE_CPU`, torture tests). Separate change.

## Breaking changes

- [x] None.

## Rollout

- [x] `README.md`: no change needed (no make target or variable changed)
- [x] `memory/` files updated
- [x] `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #174 merged as bc3f584)

## Testing commands

```sh
bash tests/ci/test-KT-010-config-aware-tests.sh
make ci-test
make all NO_FETCH=1
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| BPF test skips without networking | `tests/ci/test-KT-010-config-aware-tests.sh` "bpf: CONFIG_NET=n is a skip" | ✅ |
| a broken BPF verifier is still reported | `tests/ci/test-KT-010-config-aware-tests.sh` "bpf: EINVAL with networking" | ✅ |
| time namespace test works without the time32 syscall | `tests/ci/test-KT-010-config-aware-tests.sh` "ns-time: works without the time32 syscall" | ✅ |
| kernels without clock_gettime64 still work | `tests/ci/test-KT-010-config-aware-tests.sh` "ns-time: falls back" | ✅ |
| perf test waits for a coarse clock | `tests/ci/test-KT-010-config-aware-tests.sh` "perf: waits for the first tick" | ✅ |
| a dead perf counter is still reported | `tests/ci/test-KT-010-config-aware-tests.sh` "perf: a counter that never moves" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.vm-tests.config-aware` | `tests/ci/test-KT-010-config-aware-tests.sh` + `docs/CAPABILITIES.md#cap.vm-tests.config-aware` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAPs from story §9 all appear in `docs/CAPABILITIES.md` | ✅ |
| `make verify-traceability` passes | ✅ |
| `make ci-test` passes | ✅ |
| `make all NO_FETCH=1` (both fixes merged, 10 configs × 4 arches) | ✅ all 36 kernels that built: 52/52; 4 riscv kernels did not compile (see Lens 5) |
| `make dev-test` passes | ✅ paths=63/71 (88%), 364s, `SEED=615496996` |
| `memory/` files updated where applicable | ✅ |

### Lens 4 — VM evidence

| Test | Kernel | Before | After |
|---|---|---|---|
| `490_bpf` | tinyconfig + `BPF_SYSCALL=y`, `NET=n`, x86_64 and arm64 | FAIL errno=22 | skip |
| `350_ns-time` | archived randdefnsconfig i386, v7.4-rc7 run | FAIL | pass |
| `400_perf-events` | tinynsconfig i386, guest without TSC and kvm-clock (3 boots each) | FAIL count=0 | pass, 4000000 ns |

The archived `rand500config` arm64 kernel from the v7.3.11-rc1 run did not finish
booting locally within 90 s with either version, so `490_bpf` was shown on
`NET=n` kernels built for this purpose instead.

### Lens 5 — Full run (2026-12-25, v7.4-rc5, KT-009 and KT-010 merged)

- 36 of 40 kernels built and booted; every VM test passes on all of them.
- `kunitconfig`, `kunitnsconfig`, `randdefconfig` and `randdefnsconfig` on riscv fail
  to compile with `CONFIG_RISCV_USER_CFI=y` and the local GCC 16.2.1
  (`arch/riscv/kernel/alternative.c`). Unrelated to this change, so untested there.

### Lens 6 — Post-merge (2026-12-25)

CI on PR #174: `lint → programs → ci-test` pass (1m55s). On merged `dev` (bc3f584),
`tests/`, `lib/`, `configs/` and the `Makefile` are identical to the tree used for
the full run in Lens 5. Not yet run on the hetzner-staging host.
