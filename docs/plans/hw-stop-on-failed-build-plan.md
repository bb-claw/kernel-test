# hw-stop-on-failed-build: plan

**Branch**: `fix/hw-stop-on-failed-build`
**Status**: shipped

## Situation

`make hw` went on after a failed build. It deployed the kernel image of an earlier run, and the board
passed 52/52 tests. The report said `INFRA_FAIL` next to `52/52`, a result of the wrong kernel.

## Goals

1. `make hw` skips deploy and board test when the build or the initramfs fails, and still reports.
2. `make hw-full` skips the board only when the board's own build failed.
3. `make hw-deploy` fails without a successful build, and leaves the TFTP directory alone.

## Design decisions

- **`hw-deploy` checks `STATUS=PASS` in `build.status`**, so it is also safe when run alone.
- **`hw` and `hw-full` remove the board's old `build.status` and `vm.status` first.** `make build` can
  stop in preflight, before `build.sh` runs; old results would then be deployed or reported as new.
- **A missing kernel or initramfs is an error now**, not a warning: the board would load an old one.
  A missing DTB stays a warning, because it may be copied by hand.

## Scope

- `Makefile` (`hw-deploy`, `hw`, `hw-full`)
- `tests/ci/test-hw-stop-on-failed-build.sh` (new)
- `tests/ci/README.md`, `memory/workflows.md`, `CHANGELOG.md`

## Breaking changes

`make hw-deploy` now exits non-zero without a successful build, a kernel or an initramfs.

## Testing

`make lint`, `make ci-test`, and `make hw` with a seed file that does not exist.
