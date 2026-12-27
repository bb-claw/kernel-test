# hw-build-programs: plan

**Branch**: `fix/hw-build-programs`
**Status**: shipped

## Situation

A 7.4-rc5 run on the VisionFive 2 skipped 32 checks instead of 20 and still reported 52/52. The riscv
test programs (`tests/ns/`, `tests/programs/`) were missing: some CI tests clean them and rebuild only
x86_64. `make all` builds the programs in every run, `make hw` and `make hw-full` did not.

## Goals

1. `make hw` and `make hw-full` build the test programs before the initramfs.

## Design decisions

- **Same rule as `make all`**: if the programs do not build, the run goes on. `initramfs.sh` warns, and
  the tests that need them are skipped.
- **After the kernel build**, so a failed build still ends the run at once.

## Scope

- `Makefile` (`hw`, `hw-full`), `tests/ci/test-hw-stop-on-failed-build.sh`
- `memory/workflows.md`, `CHANGELOG.md`

## Non-goals

- CI tests that clean the programs of the clone they run in.
- Counting skipped tests in the report.

## Breaking changes

None.

## Testing

`make lint`, `make ci-test`, and `make hw` without a board after deleting the riscv programs.
