# hw-test-wrong-kernel: plan

**Branch**: `fix/hw-test-wrong-kernel`
**Status**: shipped

## Situation

`make hw` in the mainline clone built 7.4-rc5 and reported `PASS`, 52/52, on the VisionFive 2. The board
had booted 7.3.11-rc1: the TFTP server serves the `tftp/` directory of another clone. Nothing compared
the booted kernel with the built one.

## Goals

1. A board run fails when the board booted another kernel than the one built here, also when it is an
   older build of the same version.
2. The report names both versions and the likely cause.

## Design decisions

- **Look up the version line of the boot log in the built `Image`.** It contains the build time, so it
  tells two builds of the same version apart. Version numbers alone would not.
- **One matching copy is enough.** The log contains the line twice, and serial output can be damaged.
- **No version line or no uncompressed image: warn, do not fail.** The kernel is then unknown, not wrong.
- **`BOOT=FAIL` with a reason**, not a new status: the report and its exit code already handle it.

## Scope

- `lib/board.sh`, `tests/ci/test-board-serial.sh`
- `memory/workflows.md`, `CHANGELOG.md`

## Non-goals

- Finding out which directory the TFTP server serves, or changing it.
- Correcting older reports.

## Breaking changes

A board run that booted another kernel is now `FAIL` instead of `PASS`.

## Testing

`make lint`, `make ci-test`, and the check on two recorded VisionFive 2 boot logs with their real images.
