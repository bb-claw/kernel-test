# KT-017 — odebug-false-alarm: plan

**Story**: [`docs/stories/KT-017-odebug-false-alarm.md`](../stories/KT-017-odebug-false-alarm.md)
**Branch**: `fix/KT-017-odebug-false-alarm`
**Status**: shipped

## Situation

The log checks search for the text `BUG:`. It is also the end of `ODEBUG:`, the prefix of the
kernel's object debugging code, so `ODEBUG: selftest passed` was counted as a kernel bug.

## Design decisions

- **`BUG:` must be a word of its own.**
- **`ODEBUG:` lines stay failures, except the passed selftest.** Real errors, such as
  `ODEBUG: free active (active state 0)`, were caught only through the same accidental match.
  The word rule alone would turn them into mere warnings.
- **Keep the option in the random configs.** The selftest is useful; the check was wrong.

## Scope

- `tests/custom/030_check-dmesg.sh`, `tests/programs/snapshot/snapshot.c`
- `lib/dmesg.sh` (`make dmesg`), `scripts/config-archive.sh` (failure detail)
- `tests/ci/test-KT-017-odebug-false-alarm.sh`, docs

## Non-goals

- `tests/hardware/verify.sh`: it already asks for `BUG: ` plus a known word.

## Breaking changes

- [x] None.

## Rollout

- [x] `README.md`: no change needed (no target or variable changed)
- [x] `memory/test-inventory.md`, `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #194 merged as 9596367)

## Testing commands

```sh
bash tests/ci/test-KT-017-odebug-false-alarm.sh
make replay CONFIG_FILE=<archived config with DEBUG_OBJECTS_SELFTEST=y>
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| a passed selftest is no bug | `tests/ci/test-KT-017-odebug-false-alarm.sh` "harmless lines pass" | ✅ |
| real bugs still fail | `tests/ci/test-KT-017-odebug-false-alarm.sh` "real bugs fail" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.vm-tests.log-bug-detection` | `tests/ci/test-KT-017-odebug-false-alarm.sh` + `docs/CAPABILITIES.md#cap.vm-tests.log-bug-detection` | ✅ |

### Lens 3 — Real run

The riscv `rand500config` that failed on the server on 2026-12-25 (50/52), rebuilt with
`make replay`: 52/52, with `ODEBUG: selftest passed` in the log. `RISCV_USER_CFI` had to be
switched off by hand, because `make replay` does not apply the KT-015 workaround.

The new test on the old code: 11 of 29 checks fail.
