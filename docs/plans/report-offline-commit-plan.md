# report-offline-commit: plan

**Branch**: `fix/report-offline-commit`
**Status**: shipped

## Situation

`report.sh` runs `git pull` in the data repo before it commits the report. Without network the pull
fails and the script stops: the report is written but not committed. This hits every board run while
the laptop is on the Shelly's own Wi-Fi (KT-018).

## Goals

1. Without network the report is committed locally, with a warning.
2. With network nothing changes: pull first, then commit. A merge conflict still stops the script.

## Design decisions

- **`git fetch` decides**, not the result of `git pull`: pull fails for both reasons, and after a
  conflict no commit may follow.

## Scope

- `lib/report.sh`, `tests/ci/test-report-offline-commit.sh` (new)
- `tests/ci/README.md`, `docs/specs/hw-shelly-setup.md`, `CHANGELOG.md`

## Breaking changes

None.

## Testing

`make lint`, `make ci-test`.
