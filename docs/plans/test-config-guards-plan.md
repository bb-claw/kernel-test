# test-config-guards: plan

**Branch**: `fix/test-config-guards`
**Status**: in-progress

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

## Testing commands

```sh
bash tests/ci/test-ns-time-fix.sh
make all NO_FETCH=1
```
