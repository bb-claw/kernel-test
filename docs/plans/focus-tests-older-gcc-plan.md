# focus-tests builds with older compilers: plan

**Branch**: `fix/focus-tests-older-gcc`
**Status**: done

## Situation

`ci-patch` on `dev` failed after the merge of #224: `test-valgrind.sh` builds `focus-tests` with `-fanalyzer`, and the gcc of
the CI server calls the wait loop in `tty_other()` endless. gcc 16 on the laptop accepts it, so the local run passed. PR checks
do not run `ci-test`, so the PR was green.

## Change

The loop calls `sched_yield()` after 100,000 rounds, like the loop on the other side already does. A busy computer then
also gets the CPU back. The check stays the same, and so does the short distance between the two calls that shows the bug.

## Evidence

| | gcc 14 | gcc 15 | gcc 16 | Bug found on 7.3.11-rc1, 3 runs of 20,000 rounds |
|---|---|---|---|---|
| before | error | error | ok | 7615 to 8335 |
| after | ok | ok | ok | 7664 to 8427 |
