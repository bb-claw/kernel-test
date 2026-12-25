# KT-016 — riscv-kunit-suites: plan

**Story**: [`docs/stories/KT-016-riscv-kunit-suites.md`](../stories/KT-016-riscv-kunit-suites.md)
**Branch**: `fix/KT-016-riscv-kunit-suites`
**Status**: shipped

## Situation

`olddefconfig` drops an option silently when its menu is closed or its name is unknown.
Both happened to our KUnit suites:

1. The riscv defconfig contains `# CONFIG_RUNTIME_TESTING_MENU is not set`. Seven suites sit
   below that menu: list, memcpy, overflow, rational, siphash, slub, stackinit.
2. `LINEAR_RANGES_KUNIT_TEST` does not exist. The option is `LINEAR_RANGES_TEST`, so this
   suite never ran on any architecture.

Passing tests were counted, missing ones were not, so the reports showed `29/29`.

## Design decisions

- **Switch the menu on in the profile, not in a riscv overlay.** Other defconfigs may close
  it later.
- **Compare the request with the final `.config`.** That catches both causes, and future ones.
- **Warn, do not fail.** Kernels rename suites, and that must not turn a good run red. The
  Notes column of the report makes it visible.
- **`OF_UNITTEST` is not checked.** It is no KUnit suite, and x86 does not have it.

## Scope

- `configs/kunitconfig.config`, `configs/kunitrandconfig.config`
- `lib/build.sh` (`KUNIT_DROPPED` in `build.status`), `lib/report.sh`
- `tests/ci/test-KT-016-riscv-kunit-suites.sh`, docs

## Non-goals

- More suites.

## Breaking changes

- [x] None. riscv can show new KUnit failures, because it runs suites it never ran before.

## Rollout

- [x] `README.md`: no change needed (no target or variable changed)
- [x] `memory/config-profiles.md`, `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #192 merged as 1e00aa7)

## Testing commands

```sh
bash tests/ci/test-KT-016-riscv-kunit-suites.sh
make all NO_FETCH=1 CONFIGS=kunitconfig
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| riscv runs the core suites | `tests/ci/test-KT-016-riscv-kunit-suites.sh` "the suites are asked for by their real name" | ✅ |
| a missing suite is visible | `tests/ci/test-KT-016-riscv-kunit-suites.sh` "a dropped suite is named" | ✅ |
| no false alarm | `tests/ci/test-KT-016-riscv-kunit-suites.sh` "no false alarm" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.build.kunit-suites` | `tests/ci/test-KT-016-riscv-kunit-suites.sh` + `docs/CAPABILITIES.md#cap.build.kunit-suites` | ✅ |

### Lens 3 — Real run

`make all NO_FETCH=1 CONFIGS="kunitconfig tinyconfig"`, 7.3.11-rc1, 2026-12-25: 8 of 8 kernels
52/52, no suite missing. KUnit tests in `kunitconfig`, all passed:

| Architecture | Before | After |
|---|---|---|
| riscv | 29 | 265 |
| arm64 | 260 | 265 |
| x86_64, i386 | 261 | 266 |

The riscv boot takes 59 s instead of 16 s. The new test on the old code: 12 of 19 checks fail.
