# KT-011 — busybox-userland: plan

**Story**: [`docs/stories/KT-011-busybox-userland.md`](../stories/KT-011-busybox-userland.md)
**Branch**: `feat/KT-011-busybox-userland`
**Status**: shipped

## Situation

Toybox was chosen in July 2026 because it had ready static binaries for all four
architectures, and busybox.net only had old x86 ones. Its `sh` is unfinished, though.
KT-009 fixed five tests that passed without testing and banned the features behind it.
BusyBox now has current static binaries for all four architectures in its official image.

## Problems to solve

1. **The shell is wrong in silent ways.** Measured with Toybox 0.8.14: `$!`, the `wait`
   status, `! function`, `if out=$(cmd)`, `command -v` and pipes above 64 KB all fail.
   BusyBox 1.38.0 passes all of them.
2. **i386 `sleep`.** Without 32-bit time syscalls Toybox `sleep` fails and tests skip.
   BusyBox `sleep` is worse: it returns 0 without sleeping.

## Goals

1. One pinned, verified BusyBox release on x86_64, i386, arm64 and riscv.
2. No manual step on existing hosts.
3. A `sleep` that sleeps, or fails, on every i386 kernel.
4. No VM check lost compared with Toybox.
5. CI proves the shell features under the pinned binary.

## Scope

- `lib/busybox-pins.sh`, `lib/download-busybox.sh`, `lib/initramfs.sh`, `lib/bootstrap.sh`,
  `lib/tidyup.sh`, `lib/common.sh`, `Makefile` (`make busybox`), `ci-branch.yml`
- `tests/programs/syscall-tests/`: new `sleep` subcommand
- `tests/custom/150_mmap.sh`, `130_fork-exec.sh`: fixes; other VM tests: comments only
- `tests/ci/test-KT-011-busybox-userland.sh`; the Toybox bans are removed
- Docs, `CLAUDE.md`, `memory/`

No changes to: kernel config options, `lib/vm.sh`, the report, test names or test count.

## Design decisions

- **Official `busybox:1.38.0-musl` image, fetched with `curl`.** Same version and command
  list on all architectures, no Docker, no build. Archive and binary are both pinned by sha256,
  so the registry does not have to be trusted. `BUSYBOX_REGISTRY` points to a mirror.
- **The checksum is the version stamp.** Every initramfs build verifies the cached binary,
  so a bump or a damaged file fixes itself, and no separate stamp can be wrong.
- **Fetch on demand, under a lock.** Hosts such as hetzner-staging only need the new code.
- **`/bin/sleep` on i386 is a wrapper around `syscall-tests sleep`**, which calls
  `clock_nanosleep_time64` and falls back to `nanosleep` on kernels before 5.1.
- **`/proc/$$/maps` in `150_mmap`.** With `wc -l < /proc/self/maps` the shell opens the file
  in a child that is then replaced by `wc`, so the file reads as empty. Toybox ran `wc`
  inside the shell and hid this. CI now bans the pattern.
- **`/bin/true` in `130_fork-exec`.** Plain `true` is a builtin, so the 20 "fork/exec
  cycles" never forked, with either shell.
- **Bans become a contract.** Instead of banning features, CI runs them under the pinned binary.
- **The id `cap.vm-tests.toybox-safe` stays**, so that KT-009 remains traceable.

## Non-goals

- Rewriting tests only to remove old workarounds. They still work.
- Building BusyBox ourselves.

## Breaking changes

- [x] `TOYBOX_VERSION` no longer exists. Setting it in `local.mk` has no effect.
- [x] The first run needs network access to the registry once per architecture, or a filled
  `cache/`. Offline hosts: run `make busybox` elsewhere and copy `cache/busybox-*`.

## Rollout

- [x] `README.md` (target, cache contents), `DESIGN.md`, `CLAUDE.md`, `memory/` updated
- [x] `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #177 merged as 802b979)
- Old `cache/toybox-*` files are unused; `make tidyup` removes them when they are stale.

## Testing commands

```sh
make busybox
bash tests/ci/test-KT-011-busybox-userland.sh
make ci-test
make all NO_FETCH=1
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| BusyBox is pinned for every architecture | `tests/ci/test-KT-011-busybox-userland.sh` "every architecture has its own" | ✅ |
| only the pinned binary is used | `tests/ci/test-KT-011-busybox-userland.sh` "a wrong archive is refused" | ✅ |
| hosts work offline | `tests/ci/test-KT-011-busybox-userland.sh` "a cached binary needs no network" | ✅ |
| a damaged binary is replaced | `tests/ci/test-KT-011-busybox-userland.sh` "a damaged cached binary" | ✅ |
| no manual step after the update | `tests/ci/test-KT-011-busybox-userland.sh` "initramfs fetches a missing BusyBox" | ✅ |
| sleep works on i386 without 32-bit time syscalls | `tests/ci/test-KT-011-busybox-userland.sh` "sleep helper" + Lens 4 | ✅ |
| the shell does what tests expect | `tests/ci/test-KT-011-busybox-userland.sh` "shell contract" | ✅ |
| no check is lost | Lens 4 | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.vm-tests.busybox-userland` | `tests/ci/test-KT-011-busybox-userland.sh` + `docs/CAPABILITIES.md#cap.vm-tests.busybox-userland` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAP from story §9 appears in `docs/CAPABILITIES.md` | ✅ |
| `make lint check-docs verify-traceability` passes | ✅ |
| `make ci-test` passes | ✅ 61 of 61 files |
| VM scripts pass shellcheck 0.8.0 (the CI version) | ✅ |
| `make dev-test` passes | ✅ paths=64/71, 234s, `SEED=466280559`. The first run ran out of time (19/71): the full ccache had dropped three kernels, which were rebuilt |
| Negative controls: each deliberate break fails the acceptance test | ✅ no checksum check, no lock, no i386 `sleep`, `sleep` without helper, no 64-bit syscall, `/proc/self` redirect, Toybox in place of BusyBox (9 shell checks fail) |

### Lens 4 — VM evidence

Kernel v7.4-rc5, 2026-12-25, on one x86_64 host (KVM for x86, TCG for arm64 and riscv).

- **All 37 prebuilt kernels boot and pass 52/52** (10 profiles × 4 architectures, minus the
  4 below, plus localconfig x86_64).
- **No check lost.** Every `ok`/`skip` line was compared with the last Toybox run on the 36
  kernels both have: 6560 → 6575 `ok`, 1084 → 1075 `skip`. The only differences are the 9 skips
  that became real checks (`160`, `180`, `360` on the i386 kernels without 32-bit time
  syscalls) and log formatting.
- **`make all NO_FETCH=1 CONFIGS=tinyconfig` with an empty `cache/`**: real build, BusyBox
  fetched on demand once per architecture, 4 of 4 kernels 52/52.
- **Not tested:** `kunitconfig`, `kunitnsconfig`, `randdefconfig` and `randdefnsconfig` on
  riscv, which do not compile with the local GCC 16 (see KT-009, Lens 5); VisionFive 2
  hardware; the hetzner-staging host.

### Post-merge (2026-12-25)

CI on PR #177 passed. Not yet run on the hetzner-staging host.

**Regression found after the release:** the "no check lost" comparison covered the VM test lines
but not KUnit. BusyBox `dmesg` keeps the indentation of nested KTAP results, and
`parse_serial_output` only counted lines without it: 11 instead of 260. Fixed in
`lib/common.sh`, with a nested fixture in `tests/ci/test-vm-parser.sh`.
