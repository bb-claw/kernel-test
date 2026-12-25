# KT-012 — bisect-initramfs: plan

**Story**: [`docs/stories/KT-012-bisect-initramfs.md`](../stories/KT-012-bisect-initramfs.md)
**Branch**: `fix/KT-012-bisect-initramfs`
**Status**: shipped

## Situation

Commit 4848bdc (2026-08-08) made the initramfs per (config, arch). The Makefile was
adapted, `scripts/config-bisect.sh` and `scripts/build-kconfig.sh` were not.

## Problems to solve

1. **Both scripts call `lib/initramfs.sh` with only the arch.** `kconfig-build` stops at
   once. `bisect` hid the error, booted without an initramfs, and blamed the baseline.
2. **The bisect result is lost.** The minimal config is copied to `configs/archive_failed/`
   in this repo, which moved to the data repo. The copy fails before the result is printed.
3. **Harness problems look like kernel results.** A kernel that does not compile counted
   as a healthy boot, and a `TEST_FAIL` config ended with "bug may already be fixed".

## Goals

1. `make bisect` finds the option and prints it.
2. `make kconfig-build` boots every option.
3. A step that cannot be judged stops the run with the real reason.
4. CI notices when a caller of `lib/initramfs.sh` falls behind again.

## Scope

- `scripts/config-bisect.sh`, `scripts/build-kconfig.sh`
- `tests/ci/test-KT-012-bisect-initramfs.sh`, docs

No changes to: `lib/`, the search algorithm, the archive format.

## Design decisions

- **Build the initramfs after every kernel build.** It belongs to one `.config`, because it
  carries capability markers. It takes about a second.
- **Stop instead of guessing.** Only the baseline and the full config must compile. In later
  steps an option subset that does not compile still counts as "does not reproduce".
- **Test the real scripts with fake build and VM steps.** The old test only copied the
  filename parser, so it stayed green for four months while both tools were broken.

## Non-goals

- Bisecting test failures, resuming a bisect.

## Breaking changes

- [x] The minimal config is written to `DATA_REPO/configs/archive_failed/`.

## Rollout

- [x] `README.md`: no change needed (targets and variables are the same)
- [x] `memory/workflows.md` and `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #178 merged as 4b88102)

## Testing commands

```sh
bash tests/ci/test-KT-012-bisect-initramfs.sh
make bisect CONFIG_FILE=<archived BOOT_FAIL config>
make kconfig-build SUBSYSTEM=pinctrl DRIVER=pinctrl-single ARCHS="x86_64 riscv"
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| bisect finds the option that breaks the boot | `tests/ci/test-KT-012-bisect-initramfs.sh` "bisect finds the option", "the minimal config goes to" | ✅ |
| a missing initramfs is not a kernel bug | `tests/ci/test-KT-012-bisect-initramfs.sh` "a missing initramfs is an error", "kconfig-build stops" | ✅ |
| a kernel that does not compile is not a healthy boot | `tests/ci/test-KT-012-bisect-initramfs.sh` "a kernel that does not compile" | ✅ |
| unsupported failure types are refused | `tests/ci/test-KT-012-bisect-initramfs.sh` "failure types that bisect cannot check" | ✅ |
| kconfig-build boots every option | `tests/ci/test-KT-012-bisect-initramfs.sh` "kconfig-build boots every option" | ✅ |
| callers and initramfs.sh stay in step | `tests/ci/test-KT-012-bisect-initramfs.sh` "every caller passes config and arch" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.config.bisect` | `tests/ci/test-KT-012-bisect-initramfs.sh` + `docs/CAPABILITIES.md#cap.config.bisect` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAP from story §9 appears in `docs/CAPABILITIES.md` | ✅ |
| `make lint check-docs verify-traceability` passes | ✅ |
| `make ci-test` passes | ✅ 62 of 62 files |
| Acceptance test fails without the fix | ✅ |
| `make all NO_FETCH=1 CONFIGS=tinyconfig` | ✅ 4 of 4 kernels 52/52 |

### Lens 4 — Real runs

Kernel v7.4-rc5, 2026-12-25, x86_64 host.

- **`make bisect`** on a kernel that really fails (6 candidate options, x86_64): baseline
  boots, full config fails, `CONFIG_DEBUG_TEST_DRIVER_REMOVE=y` found and confirmed alone,
  minimal config archived in the data repo. Matches the known issue in `FINDINGS.md`.
- **`make bisect`** on a config that boots: correctly reports that it no longer fails.
- **`make kconfig-build SUBSYSTEM=pinctrl DRIVER=pinctrl-single`** on x86_64 and riscv:
  2 of 2 kernels 52/52.
- **Not run for real:** bisecting a `BUILD_FAIL` config (fake build only), and a
  full-size `rand500config` with hundreds of candidates.

### Post-merge (2026-12-25)

CI on PR #178 passed. Not yet run on the hetzner-staging host.
