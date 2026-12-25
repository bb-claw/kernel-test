# KT-009 — toybox-silent-tests: plan

**Story**: [`docs/stories/KT-009-toybox-silent-tests.md`](../stories/KT-009-toybox-silent-tests.md)
**Branch**: `fix/KT-009-toybox-silent-tests`
**Status**: shipped

## Situation

Five VM tests relied on shell features that Toybox 0.8.14 `sh` does not have. They
failed silently, so the tests reported success without testing anything.

## Problems to solve

1. **`$!` is always empty.** `160_signal` never sent a signal: `kill ''` failed and the
   follow-up `kill -0 ''` was read as "process is dead", so it printed `ok`. Its busyloop
   then leaked memory until the OOM killer ended it, three times per run. On the EPYC host
   that took i386 VMs to 372 s on average and 1064 s at most (timeout 1080 s), which showed up as
   an intermittent "i386 hang". `360_ns-setns` always skipped its cross-namespace check and
   `130_fork-exec` never checked the child's exit status.
2. **There is no `command` builtin.** `030_check-dmesg` and `090_check-clocksource` start
   with `command -v dmesg`, so they skipped themselves in every 0.8.14 run (about 10 000 VMs
   since July). Boot-time problems were only visible through `480_snapshot`.
3. **`printf "$KLOG" | grep` deadlocks above 64 KB**, on 0.8.14 too. This is the KT-001 hang:
   0.8.15 was the first version that got past the `command -v` guard.

## Goals

1. Signals are delivered and the exit status proves it; an undelivered one fails.
2. The background child exit status is checked.
3. BUG and Oops in the kernel log fail the run, on every architecture and log size.
4. The active clocksource is found.
5. A foreign UTS namespace is really entered.
6. CI rejects the unsafe shell features.

## Scope

- `tests/custom/{030,090,130,160,360}_*.sh`: the five tests
- `tests/ci/test-KT-009-toybox-silent-tests.sh`: runs them under host `sh` and Toybox `sh`
- `tests/ci/test-toybox-pitfalls.sh`: three new bans
- `memory/code-quality.md`, `memory/test-inventory.md`

No changes to: `lib/`, the Toybox pin, other VM tests.

## Design decisions

- **The child publishes its own PID** with `echo $$ > file`, then `exec sleep`. No busyloop,
  so no memory leak, and arm64/riscv no longer need to skip.
- **A wrapper shell records the exit status in a file.** `wait PID` is unreliable in Toybox.
  The status (128 + signal) proves which signal killed the process.
- **Setup errors are failures, not skips**, so a broken test cannot look green again.
  The one exception is a kernel where `sleep` itself does not work.
- **`030_check-dmesg` greps a file** and recognises the riscv form `Oops [#1]`.
- **CI bans** `$!`, `! function` (Toybox ignores the `!`) and `command -v` in VM tests.

## Non-goals

- Moving to Toybox 0.8.15. The KT-001 blocker is gone, but that needs its own test run.
- Failing on kernel WARNINGs. `030_check-dmesg` reports them as `info`, as designed.

## Breaking changes

- [x] None for users. `030` and `090` can now report real problems they used to miss.

## Rollout

- [x] `README.md`: no change needed (no make target or variable changed)
- [x] `memory/` files updated
- [x] `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #173 merged as 25f3fe0)

## Testing commands

```sh
bash tests/ci/test-KT-009-toybox-silent-tests.sh
make ci-test
make all NO_FETCH=1
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| signals are delivered and verified | `tests/ci/test-KT-009-toybox-silent-tests.sh` "signals are delivered" | ✅ |
| an undelivered signal fails the test | `tests/ci/test-KT-009-toybox-silent-tests.sh` "a target that dies without the signal" | ✅ |
| background child exit status is checked | `tests/ci/test-KT-009-toybox-silent-tests.sh` "background child exit status" | ✅ |
| the kernel log is really scanned | `tests/ci/test-KT-009-toybox-silent-tests.sh` "kernel log is really scanned" | ✅ |
| a large kernel log does not hang | `tests/ci/test-KT-009-toybox-silent-tests.sh` "a log above 64 KB" | ✅ |
| the clocksource is found | `tests/ci/test-KT-009-toybox-silent-tests.sh` "clocksource falls back" | ✅ |
| a foreign namespace is entered | `tests/custom/360_ns-setns.sh` in the VM (needs root) | ✅ |
| a kernel without a working sleep is not blamed | `tests/ci/test-KT-009-toybox-silent-tests.sh` "a kernel without a working sleep" | ✅ |
| unsafe shell features stay out | `tests/ci/test-toybox-pitfalls.sh` | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.vm-tests.toybox-safe` | `tests/ci/test-KT-009-toybox-silent-tests.sh` + `docs/CAPABILITIES.md#cap.vm-tests.toybox-safe` | ✅ |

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

- `130`, `160`, `360`: pass on defconfig x86_64, i386, arm64 and riscv, with status
  143/137/138 and "entered foreign UTS namespace".
- `160` on tinyconfig: x86_64 passes, i386 skips visibly (no working `sleep`).
- `030`, `090`: pass on eight kernels, including two that log WARNINGs.

### Lens 5 — Full run (2026-12-25, v7.4-rc5, KT-009 and KT-010 merged)

- 36 of 40 kernels built and booted; every VM test passes on all of them.
- `kunitconfig`, `kunitnsconfig`, `randdefconfig` and `randdefnsconfig` on riscv fail
  to compile with `CONFIG_RISCV_USER_CFI=y` and the local GCC 16.2.1
  (`arch/riscv/kernel/alternative.c`). Unrelated to this change, so untested there.
- The first pass found one failure: `360_ns-setns` on rand500nsconfig i386, where
  `sleep` does not work. Fixed with a visible skip; all 36 kernels were then rerun.

### Lens 6 — Post-merge (2026-12-25)

CI on PR #173: `lint → programs → ci-test` pass (1m46s). On merged `dev` (bc3f584),
`tests/`, `lib/`, `configs/` and the `Makefile` are identical to the tree used for
the full run in Lens 5. Not yet run on the hetzner-staging host.
