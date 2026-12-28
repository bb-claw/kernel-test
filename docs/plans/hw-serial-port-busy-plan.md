# hw-serial-port-busy: plan

**Branch**: `fix/hw-serial-port-busy`
**Status**: shipped

## Situation

On 2026-12-28 `picocom` was open during `make hw`. Both programs read the same serial port, and each
got part of the output. The report said PASS with 50/50 tests; without `picocom` it was 52/52.

## Goals

1. `make hw-test` stops with the name of the program if the port is already open.
2. It stops before the board reset, and no old result remains.

## Design decisions

- **Stop, not warn.** The result is wrong without any other sign.
- **Look in `/proc/*/fd`.** Needs no extra package (`fuser` is not always installed).
- **Skip pseudo-terminals.** `socat` provides them for the CI tests and keeps them open itself.

## Non-goals

- Programs opened after the check, and processes of other users.

## Scope

- `lib/board.sh`, `tests/ci/test-hw-serial-port-busy.sh` (new)
- `tests/ci/README.md`, `memory/workflows.md`, `CHANGELOG.md`

## Breaking changes

`make hw-test` now fails if the port is open elsewhere.

## Testing

`make lint`, `make ci-test`, and `make hw-test` with `picocom` on the real port.
