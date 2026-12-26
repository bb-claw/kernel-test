# hw-deploy-dtb-toolchain: plan

**Branch**: `fix/hw-deploy-dtb-toolchain`
**Status**: shipped

## Situation

A `make hw BOARD_CONFIG=randdefconfig` run on the VisionFive 2 booted and passed 52/52 tests, but the
report said `FAIL` because of a config `MISMATCH`. `make hw-deploy` built the device trees without the
`LD=ld.lld` of the kernel build. Kbuild noticed the other linker and rewrote `.config`, so it no longer
matched the checksum in `build.status`. The report also archived the rewritten config. It happens
whenever the build directory has no DTB yet.

## Goals

1. `make hw-deploy` leaves `.config` unchanged, after an LLD build and after a BFD build.
2. A failed DTB build is reported instead of being hidden.

## Design decisions

- **A script, `lib/build-dtb.sh`, instead of Makefile lines**: it can use `lib/common.sh` and be tested.
- **The linker comes from `LINKER=` in `build.status`**, which `build.sh` writes. Detecting it again
  could give a different answer, e.g. when `USE_LLD` changed in between.
- **`.config` is compared, not restored.** If it still changes, a warning says so; restoring it would
  hide that the DTB was built with other settings.

## Scope

- `lib/build-dtb.sh` (new), `Makefile` (`hw-deploy`)
- `tests/ci/test-hw-deploy-dtb.sh` (new)
- `README.md`, `lib/README.md`, `tests/ci/README.md`, `memory/project.md`, `CHANGELOG.md`

## Non-goals

- Rebuilding a DTB that already exists in the build directory.
- A random profile with the VisionFive 2 drivers pinned.

## Breaking changes

None.

## Testing

`make lint`, `make ci-test`, and the DTB build on a real stable-rc tree configured with LLD.
