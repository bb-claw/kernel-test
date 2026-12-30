# What to test now: top 5 from the kernel lists, 16 to 30 December 2026

Story: [KT-020](../stories/KT-020-lkml-focus.md) · Plan: [KT-020 plan](../plans/KT-020-lkml-focus-plan.md)

7.4 was released on 20 December. Since then the 7.5 merge window is open, and stable got two large updates
(7.3.10 with 1124 patches, 7.3.11 with 359).

| # | Area | Why now | Our tests today | Result of the trial run |
|---|---|---|---|---|
| 1 | TCP and MPTCP | 61 fixes in 7.3.10 and 7.3.11, the most of any core area; a use-after-free reached 6.6.167-rc1 and 6.1.197-rc1 | none, only `ping` on `lo` | passes on 7.4-rc7 and 7.3.11-rc1 |
| 2 | io_uring | 24 fixes queued for 7.4.y, 21 for 7.3.y, new operations in 7.5 | one empty request (NOP) | **finds 2 known bugs** on 7.4-rc7 and 7.3.11-rc1 |
| 3 | Mounts, overlayfs, pidfd | 7.5 changes how every unmount works and adds pidfd calls; overlayfs permission fix in 7.4 and 7.3.11 | bind mount only | **finds the overlayfs bug** on 7.3.10, fixed on 7.3.11-rc1; the 7.5 parts are still untested |
| 4 | tty and pty | a race reported on 29 December has no fix yet; 214 commits in 7.5 | none | **finds the open bug** on both |
| 5 | perf events | 5 use-after-free fixes in two weeks, one reachable without root | one counter | passes, but needs KASAN to show anything |

**These checks are now VM tests 510 to 560: `make focus`, or `make focus-weekly` for a weekly run (KT-020).** A check
that finds a bug fails, also if the bug is known; the reason and a link are in `tests/focus-checks.txt`.
The results below are from the trial before that.

**Two gaps in our setup matter more than any single test.** The VMs have one CPU, so races between CPUs
hardly ever happen. And no profile has KASAN, so a use-after-free usually passes unseen.

## How the top 5 were chosen

Sources: the subscribed lists (stable, announce, serial, gpio, iio, riscv, qemu-riscv, janitors), 17,662 mails since
16 December, and the pull requests merged into mainline since 20 December. The list `linux-kernel` itself is not
subscribed; its larger changes are covered by the pull requests, but discussions that never led to a merge are not.

An area ranks high when it changed a lot, a bug there hurts many users, we test it badly, and a small VM without disk
or special hardware can show the bug. File systems on disk (98 fixes) and KVM (42) changed more than most, but fail the last point.

Trial run: a throw-away program in QEMU with KVM on x86_64, on kernels we already had: `defconfig` for 7.4-rc7 and 7.3.11-rc1,
`localconfig` for 7.3.10 and 7.3.11-rc1. No 7.5 kernel was tested yet.

## 1. TCP and MPTCP

**What changed.** Binding a port, choosing the congestion control for an accepted connection, round-trip times,
closing MPTCP connections. 21 of the 61 fixes are for MPTCP.
[Report of the use-after-free](https://lore.kernel.org/r/d4fc8332-58f2-4c9f-96a7-d7a22ccfd7a8@kernel.org) (patches dropped before release).

**How to test.** Over `lo`, once as TCP and once with `IPPROTO_MPTCP`:

| Check | Expected |
|---|---|
| Bind an IPv6 socket for both protocols to a port that IPv4 uses | `EADDRINUSE` |
| The same with `IPV6_V6ONLY` | works |
| Listener uses `reno`, look at the accepted connection | also `reno` |
| 2000 connections, 100 bytes to 64 KiB, half of them closed with a reset | all data correct, no kernel report |

All four pass: TCP on 7.4-rc7 and 7.3.11-rc1, MPTCP on 7.3.11-rc1.

## 2. io_uring

**What changed.** Fixes for receive, wait and cancel, sent to every stable series on 26 December
([7.4.y series](https://lore.kernel.org/r/20261226034232.3326424-1-axboe@kernel.dk)).

| Check | Expected | 7.4-rc7 and 7.3.11-rc1 |
|---|---|---|
| `SOCK_SEQPACKET` with records of 50 and 100 bytes, receive 120 with `MSG_WAITALL` | 50 | **120**, two records mixed |
| Multishot receive with a limit of 100, 1000 bytes waiting | 100 | **1000** |
| `WAITID` on a non-blocking pidfd of a running child | `-EAGAIN` | correct; **0 on 7.3.10**, fixed in 7.3.11 |

The first two are fixed in 7.5 and queued for the next 7.4.y and 7.3.y.

## 3. Mounts, overlayfs, pidfd

**What changed.** In 7.5 an unmount no longer waits for all CPUs if nobody else uses the mount. It also forbids mounts on the
link `/proc/self`, and adds `PIDFD_GET_EXE`, `PIDFD_GET_CWD`, `PIDFD_GET_ROOT` and `PIDFD_GETFD_NO_SHARED_FILES`.
[The overlayfs fix](https://lore.kernel.org/r/20261221155106.712780175@linuxfoundation.org) stops users from changing
`system.*` attributes of files they do not own.

| Check | Expected | 7.4-rc7 and 7.3.11-rc1 |
|---|---|---|
| Mount a file on the link `/proc/self` | refused since 7.5 | allowed |
| 500 mounts and unmounts, also while another process uses the mount | all work, no kernel report | works, without the second process |
| `setxattr("system.kt")` on a foreign file in an overlay | `EPERM`, file not copied up | correct on 7.3.11-rc1; **on 7.3.10 the file is copied up**; 7.4-rc7 not run |
| New pidfd calls compared with `/proc/<pid>/{exe,cwd,root}` | same paths | skipped, not there before 7.5 |
| `pidfd_getfd()` on itself with the new flag | `ELOOP` | skipped |

## 4. tty and pty

**What changed.** [The report](https://lore.kernel.org/r/6b345f72.0792333c.a44eb.b8f4@mx.google.com): if one thread calls
`tcflow(TCIOFF)` while another calls `tcflow(TCOON)`, output can stay stopped for good. The tty maintainer asked the
reporter for a patch on 30 December. 7.5 also reworks tty reads, writes and locking.

| Check | Expected | 7.4-rc7 and 7.3.11-rc1, 2 CPUs |
|---|---|---|
| 20,000 rounds of both calls at the same time, then write | output always runs again | **stuck in 32 to 42 % of the rounds**, first after 4 to 43 |
| The same without `TCIOFF` (control, 7.4-rc7) | always runs | 0 stuck |

The two threads must wait for each other by spinning. With a normal thread barrier the bug did not show in 20,000 rounds.

## 5. perf events

**What changed.** Several places used a task that had already exited.
[Latest series](https://lore.kernel.org/r/20261224142827.762700-1-tristmd@gmail.com), still under review.

**How to test.** Processes with inherited counters start children and exit, while the parent attaches new counters to
them, for a few seconds on 2 CPUs with KASAN. Expected: no kernel report. A pass is weak evidence, because the race is rare.

## Next in line

- Bind mount of a mount namespace file fails at random on 6.18.y
  ([report](https://lore.kernel.org/r/CAJ-ks9n_fxUs+rEDze9Wi-DAz_1ZtvDGYQX1Rkyz_RT3d2tv=w@mail.gmail.com), queued). We do not test 6.18.y.
- Concurrency IDs of restartable sequences (rseq) after `exec`, many fixes in 7.5.
- System V message queues: receive after losing the permission, fixed in 7.3.10.
