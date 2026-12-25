---
id: KT-011
slug: busybox-userland
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "feat/KT-011-busybox-userland"
plan: "docs/plans/KT-011-busybox-userland-plan.md"
---

# KT-011 — The test VMs run on BusyBox, with a shell that works

For the maintainer who writes and reads VM tests. Toybox `sh` is unfinished: `$!` is
empty, `wait` loses the exit status, `if out=$(cmd)` is always true, and a pipe above
64 KB hangs. Such bugs made five tests pass without testing (KT-009), and every new test
had to work around them. BusyBox `sh` has none of them.

## 1. Who is the operator/user?

The maintainer, who relies on "52/52 passed" and adds VM tests.

## 2. When does the story fire?

On every VM boot, on every host. The first run after the update fetches BusyBox by itself.

## 3. What does success look like?

- Every kernel that passed with Toybox passes with BusyBox, with no check lost.
- The signal and timer tests also run on i386 kernels without 32-bit time syscalls.
- `make ci-test` runs the shell features VM tests rely on under the pinned BusyBox.

## 4. How urgent?

- [x] Important (reliability): the KT-009 bugs are fixed one by one; this removes their cause.

## 5. Happy path

```
git pull
make all NO_FETCH=1 CONFIGS=tinyconfig ARCHS=i386
# INFO  Downloading busybox-i386 1.38.0...
# dmesg-tinyconfig-i386.txt:
#   ok: SIGTERM terminates background process (status 143)
```

## 6. Edge cases / failure modes

- No network, binary cached → works offline.
- No network, nothing cached → the initramfs step fails and names `make busybox`.
- Archive or binary has a wrong checksum → refused, nothing installed.
- Cached binary damaged, or pin bumped → replaced.
- Parallel initramfs builds → one download per architecture.
- i386 with `CONFIG_COMPAT_32BIT_TIME=n` → BusyBox `sleep` returns 0 at once, so i386 uses
  our helper. Without the helper `sleep` fails, and tests skip visibly.

## 7. Out of scope

- Rewriting the VM tests to drop old workarounds that do no harm.
- Building BusyBox from source.
- Unbootable options in random configs.
- `usleep` and `timeout` on those i386 kernels: no test uses them.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: BusyBox is pinned for every architecture
  Given x86_64, i386, arm64 and riscv
  When  the pins are read
  Then  each has its own archive and binary checksum

Scenario: only the pinned binary is used
  Given an archive with a wrong checksum
  When  BusyBox is downloaded
  Then  the download fails and nothing is installed

Scenario: hosts work offline
  Given a cached binary with the right checksum
  When  the network is down
  Then  the download step succeeds

Scenario: a damaged binary is replaced
  Given a cached binary with a wrong checksum
  When  BusyBox is requested
  Then  the pinned binary is restored

Scenario: no manual step after the update
  Given an empty cache
  When  several initramfs builds start in parallel
  Then  all succeed and BusyBox is downloaded once per architecture

Scenario: sleep works on i386 without 32-bit time syscalls
  Given an i386 initramfs
  When  a test calls sleep
  Then  the helper uses clock_nanosleep_time64
  And   it fails instead of returning early when it cannot sleep

Scenario: the shell does what tests expect
  Given the pinned BusyBox
  When  the features that Toybox got wrong are run
  Then  each gives the correct result

Scenario: no check is lost
  Given all kernels that passed with Toybox
  When  they boot with BusyBox
  Then  every VM test passes and no check disappears
```

## 9. Capabilities delivered or extended

- NEW `cap.vm-tests.busybox-userland` — pinned BusyBox userland on all four architectures.
- KEPT `cap.vm-tests.toybox-safe` — same promise, now checked under BusyBox.

## References

- Plan: `docs/plans/KT-011-busybox-userland-plan.md`
- Acceptance test: `tests/ci/test-KT-011-busybox-userland.sh`
- Related: KT-001 (Toybox 0.8.15 revert), KT-009 (tests that passed without testing)
- PR: https://github.com/bb-claw/kernel-test/pull/177
- Capabilities: `docs/CAPABILITIES.md`
