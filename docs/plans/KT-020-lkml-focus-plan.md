# KT-020 — lkml-focus: plan

**Story**: [`docs/stories/KT-020-lkml-focus.md`](../stories/KT-020-lkml-focus.md)
**Summary (top 5)**: [`docs/specs/lkml-focus-2026-12-30.md`](../specs/lkml-focus-2026-12-30.md)
**Branch**: `feat/KT-020-lkml-focus` (not cut yet)
**Status**: ready for review, nothing implemented

## Situation

- The VM tests check basic features. There is no TCP test and no tty test, and io_uring is tested with one empty request.
- `lib/vm.sh` starts QEMU without `-smp`, so every VM has one CPU.
- No profile turns on KASAN or the lock checker; `randconfig` turns KASAN off.
- A trial program on kernels we already built found two io_uring bugs and one tty bug in 7.4-rc7 and 7.3.11-rc1, and two
  more bugs in 7.3.10 that 7.3.11 fixes. All are known on the lists. Our own tests missed them.

## What is tested

The checks and their expected results are in the summary. Each area becomes one permanent VM test, so it also runs in
`make all`, as far as the profile allows.

| Test | Program | Needs | Without it |
|---|---|---|---|
| `510_tcp-loopback` | `syscall-tests tcp`, `mptcp` | `INET`; `MPTCP` | skip |
| `520_io-uring-results` | `syscall-tests io_uring-results` | `IO_URING` | skip |
| `530_mount-overlay-pidfd` | `syscall-tests mounts`, `overlay`, `pidfd` | `OVERLAY_FS`; 7.5 for the new pidfd calls | skip per check |
| `540_tty-flow` | `syscall-tests tty-flow` | `UNIX98_PTYS`, 2 CPUs | skip |
| `550_perf-attach-exit` | `syscall-tests perf-exit` | `PERF_EVENTS`, 2 CPUs | skip |

Each test ends after at most 10 seconds with KVM. On arm64 and riscv, which are emulated, the number of rounds is lower.

## Design decisions

### One new profile, `focusconfig`

`defconfig` plus `OVERLAY_FS`, `USER_NS`, `MPTCP`, `KASAN` and `PROVE_LOCKING`. It boots with 2 CPUs and 1 GB of memory.
It is not part of `CONFIGS`, because KASAN makes building and booting slower. `make focus` runs
`make all NO_FETCH=1 CONFIGS=focusconfig`, so reports, comparison and archive work without changes.

Rejected: KASAN in `defconfig`. All existing results would no longer be comparable.

### `VM_SMP`, default 1

`lib/vm.sh` gets `-smp "$VM_SMP"`; only `focusconfig` uses 2. Changing all profiles to 2 CPUs would be useful,
but could change their results, so that is a decision of its own.

### Known bugs do not turn every run red

`tests/known-bugs.txt` has one line per check: name, first fixed version per series, link. Example:

    io_uring-seqpacket-waitall  7.5  https://lore.kernel.org/r/20261226034232.3326424-25-axboe@kernel.dk
    tty-tcoon-race              -    https://lore.kernel.org/r/6b345f72.0792333c.a44eb.b8f4@mx.google.com

`-` means there is no fix yet. When a stable version with the fix is out, for example 7.4.1, it is added to the line. A bug found on
a version without the fix prints `known:`, otherwise `FAIL:`. The report counts the `known:` lines, so they stay visible.

Rejected: always fail. `make all` would be red for weeks because of the tty bug, and a new failure would not stand out.

### A kernel report is a failure

`030_check-dmesg` runs before the new tests and treats WARNINGs as information. So the new tests compare the kernel log
before and after their own checks, and fail on `BUG:`, `KASAN:` and lock checker reports.

### `make lkml-scan` counts, it does not decide

`scripts/lkml-scan.sh` (Bash and awk) reads subject, date and Message-ID from the folders in `LKML_MAILDIR`, which is set in
`local.mk` because the path is personal. It counts each patch title once, however many series or versions it was sent to.
Output: area, number of patches, bug reports, our test or "no test". It opens files read-only and prints no names or addresses.

The mails are already on the laptop. lore.kernel.org answers scripts with an error on its search page, and a copy of its
archive was not finished after 9 minutes.

## Steps

1. `VM_SMP` and `focusconfig`; the 52 existing tests must pass on it. **If KASAN is too slow on arm64 or riscv, it stays on x86_64 only.**
2. Tests 510 to 550, one commit each. Every check must first show its bug on a kernel without the fix, then pass with it.
3. `known-bugs.txt` and the `known:` lines in `lib/vm.sh` and the report.
4. `make lkml-scan`.
5. `make focus` on 7.5-rc1 (expected on 3 January 2027) and on the next 7.3.y or 7.4.y rc.

## What the trial run has shown, and what not

| Check | Bug seen | Pass seen with the fix |
|---|---|---|
| io_uring seqpacket, multishot limit | yes, 7.4-rc7 and 7.3.11-rc1 | no, needs 7.5 |
| io_uring waitid on pidfd | yes, 7.3.10 | yes, 7.3.11-rc1 |
| Mount on `/proc/self` | old behaviour seen on both | no, needs 7.5 |
| overlayfs attribute | yes, 7.3.10 | yes, 7.3.11-rc1 |
| pidfd calls | skip seen | no, needs 7.5 |
| TCP | no, passes | no kernel with the bug tried |
| MPTCP | no, passes on 7.3.11-rc1 | no kernel with the bug tried |
| tty | yes, on both; 0 of 20,000 in the control run | no fix exists |
| perf | no, passes without KASAN | no |

A build of 7.5 for the missing column was stopped, because the laptop was busy. Step 2 closes these gaps.

## Scope

- `lib/vm.sh`, `lib/build.sh`, `lib/report.sh`, `configs/focusconfig.config`, `Makefile` (`focus`, `lkml-scan`, `VM_SMP`, `LKML_MAILDIR`)
- `tests/custom/510` to `550`, `tests/programs/syscall-tests/`, `tests/known-bugs.txt`
- `scripts/lkml-scan.sh`, `tests/ci/test-KT-020-lkml-focus.sh`
- `README.md`, `CLAUDE.md`, `memory/` (project, workflows, test-inventory, config-profiles), `docs/CAPABILITIES.md`, `CHANGELOG.md`

No changes to: existing profiles, `make all` defaults, fetch, the mail setup.

## Risks

- **Timing.** The tty check needs both CPUs at once. On a busy host it may miss the bug, so a pass is weaker than a failure.
- **perf** is the weakest of the five: a pass proves little. If it never shows a report on a kernel with the bug, it is dropped.
- **Unclear rule for pty.** POSIX lets a pty ignore `TCIOFF`. The check only tests that output runs after `TCOON`, which does not depend on that.
- **The summary gets old.** The tests stay useful, the ranking does not. So the date is part of the file name.

## Questions for the review

1. Known bugs: `known:` and pass, as planned here, or fail?
2. Should `linux-kernel` or `netdev` be subscribed? Without them, TCP and general discussions are seen only through stable.

## Testing commands

```sh
bash tests/ci/test-KT-020-lkml-focus.sh       # fake mail folder, version rules, VM options; no kernel, no network
make focus ARCHS=x86_64
make all NO_FETCH=1 CONFIGS="tinyconfig defconfig"   # old results unchanged, five more tests
make dev-test && make ci-test
```

## Shipping evidence (fill at pre-ship audit)

| Scenario (from story §8) | Planned test | Status |
|---|---|---|
| the five areas are tested | real `make focus` run on x86_64 | ❌ |
| a check finds the bug it was written for | runs on 7.4-rc7 and 7.5-rc1, table in this plan | ❌ |
| a known bug does not hide a regression | CI test: versions before, at and after the fix, and `-` | ❌ |
| races need two CPUs | CI test of the QEMU options; `make focus VM_SMP=1` | ❌ |
| a memory error fails the run | CI test with a recorded KASAN and lock checker log | ❌ |
| the lists are ranked without touching the mail | CI test: fake folder, checksum and times before and after | ❌ |
| existing profiles stay as they are | CI test: QEMU options of all old profiles have 1 CPU | ❌ |
