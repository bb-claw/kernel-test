# KT-018 — shelly-power-cycle: plan

**Story**: [`docs/stories/KT-018-shelly-power-cycle.md`](../stories/KT-018-shelly-power-cycle.md)
**Branch**: `feat/KT-018-shelly-power-cycle`
**Status**: shipped

## Situation

`board_reset()` only knows a USB relay on the reset pin. Without one the board has to restart by
itself, which a hung or crashed kernel does not do.

## Design decisions

- **Off by default.** Only `HW_SHELLY` turns it on; if set, it is used instead of the relay.
- **One request for off and on** (`toggle_after` on Gen2 and newer, `timer` on Gen1). The Shelly
  switches on by itself, so a lost connection cannot leave the board off.
- **A failure stops the run**, unlike a missing relay, which only warns: whoever sets `HW_SHELLY`
  expects a cold start. The old `vm.status` is removed, so it cannot pass for a new result.
- **Return while the power is off.** The capture then starts before the first U-Boot line.
- **The login comes from a netrc file**, not from a variable: it stays out of the process list.
- **`tests/ci/lib.sh` unsets `HW_SHELLY*`.** Make exports them from `local.mk`, and
  `test-board-serial.sh` runs `board.sh`: `make ci-test` would switch the real board.

## Scope

- `lib/shelly.sh` (new), `lib/board.sh`, `Makefile` (variables, `hw-power-cycle`)
- `tests/ci/test-KT-018-shelly-power-cycle.sh` (new), `tests/ci/lib.sh`
- `docs/specs/hw-shelly-setup.md` (new), docs

## Breaking changes

- [x] None.

## Rollout

- [x] `README.md`, `CLAUDE.md`, `memory/workflows.md`, `docs/CAPABILITIES.md`, `CHANGELOG.md` updated
- [x] Tried with the real Shelly and the board
- [x] `docs/stories/INDEX.md` row updated to `shipped`

## Testing commands

```sh
bash tests/ci/test-KT-018-shelly-power-cycle.sh
make hw-power-cycle HW_SHELLY=<address>
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| power cycle before a board test | `tests/ci/test-KT-018-shelly-power-cycle.sh` "gen1-power-cycle", "gen2-power-cycle", "board-run-uses-shelly" | ✅ |
| the Shelly fails | same file, "shelly-failures", "board-run-stops-without-power-cycle" | ✅ |
| optional | same file, "optional" | ✅ |
| CI tests leave the board alone | same file, "ci-tests-never-switch-the-board" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.hw.power-cycle` | `tests/ci/test-KT-018-shelly-power-cycle.sh` + `docs/CAPABILITIES.md#cap.hw.power-cycle` | ✅ |

### Lens 3 — Real run

| Check | Status |
|---|---|
| `make hw-power-cycle`, Shelly Plug S Gen3 with login: console silent, then a new U-Boot start | ✅ 2026-12-28 |
| `make hw` with `HW_SHELLY` set, VisionFive 2 v1.2A, v7.4-rc5: 52/52, booted kernel is the built one | ✅ 2026-12-28 |

Not tried with a real Gen1 Shelly.
