# report-board-hardware: plan

**Branch**: `feat/report-board-hardware`
**Status**: shipped

## Situation

`make hw` tests a kernel on a real board, but its report reads like a QEMU run: `Host:` is the build
machine and the subject says only `PASS on riscv`. That hides the most useful fact when the report
goes to a mailing list.

## Goals

1. A report with a board result names the board in a `Hardware:` line below `Host:`.
2. When the same report also has QEMU results (`make hw-full`), the line says which config ran on
   the board.
3. QEMU-only reports do not change.

## Design decisions

- **`board.sh` writes `BOARD=` into `vm.status`.** It is the only script that knows the run was on
  hardware. A later QEMU run rewrites the file, so the entry cannot go stale.
- **The model comes from the kernel's `Machine model:` line**, not from a variable the user would
  have to keep in step with the board. A boot that never gets that far says `unknown board`.
- **Only plain characters are kept**, because serial output ends up in `summary.html`.
- **`booted via U-Boot/TFTP` only if the log shows a TFTP transfer.**

## Scope

- `lib/board.sh`, `lib/report.sh`
- `tests/ci/test-board-serial.sh`, `tests/ci/test-report.sh`
- `README.md`, `memory/project.md`, `CHANGELOG.md`

## Non-goals

- The SoC name (JH7110): the boot log has no line for it.
- Changing the mail subject or older reports.

## Breaking changes

None. `vm.status` gets one more key, for board runs only.

## Testing

`make lint`, `make ci-test`, and a report from a recorded VisionFive 2 boot log.
