# Capabilities

A capability (CAP) is a named, verifiable property of the kernel-test harness.
Every capability must have a bidirectional link: story §9 → here → acceptance test.

`make verify-traceability` enforces:
- Every CAP id referenced in a story §9 exists here.
- Every CAP here has a non-empty `Covered by` pointer to an existing test file.

## Format

```
### cap.area.name

One-line description of what this capability guarantees.

- **Delivered by**: KT-NNN (story slug)
- **Covered by**: `tests/ci/test_KT_NNN_<slug>.sh`
```

## Registry

<!-- Add capabilities below. Keep sorted by cap id. -->
<!-- Example entry (remove this comment and copy the Format block above):  -->
<!--                                                                        -->
<!-- ### cap.install.fast-copy                                              -->
<!-- bzImage-only copy to /boot without mkinitcpio/grub-mkconfig.          -->
<!-- - **Delivered by**: KT-001                                             -->
<!-- - **Covered by**: `tests/ci/test-install-fast.sh`                     -->

### cap.maint.tidyup

Cron-safe disk reclaim: `make tidyup` deletes regenerable `build/` and scratch
dirs older than `TIDY_AGE_DAYS` (default 14) plus the stale local `cache/` ccache
fallback, always preserving the pinned BusyBox binaries and never wiping the shared
ccache object store (bounded by its own cap). `DRY_RUN=1` previews.

- **Delivered by:** KT-002 (tidyup-disk-reclaim)
- **Covered by:** `tests/ci/test-tidyup.sh`

### cap.dev-cycle.ci-release-promote

Automated SH-029 release promote: `make ci-release` fast-forwards `main` to
`dev` and pushes the `v<VERSION>` tag. The promote step pushes `main` directly,
so `main`'s required status-check context must be one the promoted SHA already
carries — kernel-test requires `patch` (from `ci-patch.yml` on push), not the
`pull_request`-only `lint → programs → ci-test`, which a merge commit never
carries. On a rejected push the recipe fails loudly with the remedy, restores
the `dev` checkout, and leaves no dangling local tag that would block the next
retry. Logic in `scripts/ci-release-promote.sh`.

- **Delivered by:** KT-004 (ci-release-promote-bypass)
- **Covered by:** `tests/ci/test-KT-004-ci-release-promote-bypass.sh`

### cap.dev-cycle.verify-changelog

Fleet-standard (SH-063) CHANGELOG freshness gate: `make verify-changelog`
passes when the current `VERSION` is documented in `CHANGELOG.md`, either via
a stamped `## [vX]` heading or a non-empty `## [Unreleased]` section. Wired
into `check-docs` alongside `verify-plan-docs` and `verify-index-status`.
`SKIP_CHANGELOG=1` bypasses for emergencies.

- **Delivered by:** KT-003 (verify-changelog)
- **Covered by:** `tests/ci/test-KT-003-verify-changelog.sh`

### cap.hw.power-cycle

With `HW_SHELLY` set, a board test starts with a power cycle through a Shelly (Gen1 or newer): one
request switches off with an automatic switch-on, and a failure stops the run. Without `HW_SHELLY`
nothing is sent. CI tests never switch the board.

- **Delivered by:** KT-018 (shelly-power-cycle)
- **Covered by:** `tests/ci/test-KT-018-shelly-power-cycle.sh`

### cap.install.uninstall

`make uninstall` removes every artefact of an installed kernel-test kernel
(vmlinuz, initramfs + fallback, System.map, preset, conf, `/lib/modules/<kver>`,
DKMS state). With no target it removes orphaned and half-removed kernels,
unowned leftover `/lib/modules` dirs, and every bootable kt kernel beyond the
newest `KEEP` (default 5, running kernel included). Never touches distro
kernels, pacman-owned module dirs, the running kernel or `99-sysrq.conf`.

- **Delivered by:** KT-005 (uninstall-kernel)
- **Covered by:** `tests/ci/test-KT-005-uninstall-kernel.sh`

### cap.install.list-kernels

`make list-kernels` lists every kernel on the system (distro, kernel-test,
debris, leftover modules) with owner, state, size, running / GRUB-default
markers and the `make uninstall` plan for the current `KEEP`; read-only.

- **Delivered by:** KT-005 (uninstall-kernel)
- **Covered by:** `tests/ci/test-KT-005-uninstall-kernel.sh`

### cap.report.prev-run-pairing

Every run's auto-diffs (`diff-prev.txt` from `lib/diff.sh`,
`warnings-diff-prev.txt` from `lib/warnings.sh`) compare it with the newest
**earlier** run of the **same label**, read verbatim from the report dir name
(`stable-rc`, `next`, `linux-next`, any `LABEL=`), preferring the same series
(major.minor) and falling back to the label's newest. Never another label,
never a later run; the first run of a label gets no diff. A bare `make diff`
picks the newest run by stamp, not by name. Logic: `report_prev_run` /
`report_newest_run` in `lib/common.sh`.

- **Delivered by:** KT-006 (report-run-pairing)
- **Covered by:** `tests/ci/test-KT-006-report-run-pairing.sh`

### cap.report.per-label-baseline

`make baseline` / `make warnings-baseline` pin the newest run (by stamp) of the
clone's own label — derived exactly as `report.sh` derives it — as
`reports/baseline-<label>` / `warnings-baseline-<label>`; `RUN=<dir>` pins a
given run under the label in its name, `BASELINE_SERIES=1` pins
`…-<label>-<series>`. `report.sh` and `warnings.sh` diff a run only against its
own label's pin (series pin first, then label pin, then a legacy global link
whose target has the same label). Baseline links are never treated as runs
(`diff.sh`, `report_prev_run`, `config-archive.sh`). Logic: `lib/baseline.sh`,
`report_baseline_for` in `lib/common.sh`.

- **Delivered by:** KT-007 (per-label-baselines)
- **Covered by:** `tests/ci/test-KT-007-per-label-baselines.sh`

### cap.config.bisect

`make bisect` finds the option that makes an archived config fail to boot or build,
and archives a minimal config. `make kconfig-build` boots one kernel per option of a
subsystem. A problem in the harness stops both instead of being blamed on the kernel.

- **Delivered by:** KT-012 (bisect-initramfs)
- **Covered by:** `tests/ci/test-KT-012-bisect-initramfs.sh`

### cap.config.random-bootable

Random configs do not fail because of our VMs. x86 VMs offer every CPU feature QEMU has
(`-cpu max`), and `rand500config` never picks an option that is proven unable to pass.
Each exclusion states its reason; options that trigger real kernel bugs stay in.

- **Delivered by:** KT-014 (bootable-random-configs)
- **Covered by:** `tests/ci/test-KT-014-bootable-random-configs.sh`

### cap.build.linker

Kernels are linked with LLD where that works, and the report names the linker that built
the kernels of that run. A known kernel bug that breaks riscv with LLD and GCC 16
(`RISCV_USER_CFI`) is avoided for as long as the kernel source has it.

- **Delivered by:** KT-015 (riscv-cfi-lld)
- **Covered by:** `tests/ci/test-KT-015-riscv-cfi-lld.sh`, `tests/ci/test-lld.sh`

### cap.build.kunit-suites

Every KUnit suite a `kunit*` profile asks for is part of the kernel. If the kernel does not
have one, the build log and the Notes column of the report name it.

- **Delivered by:** KT-016 (riscv-kunit-suites)
- **Covered by:** `tests/ci/test-KT-016-riscv-kunit-suites.sh`

### cap.host.bootstrap-safe

`make bootstrap` can be repeated at any time: it installs only missing packages, never
removes the cross-compilers, and refuses to change packages during a kernel build. Run
as root in another user's clone, it leaves no root-owned files there.

- **Delivered by:** KT-013 (bootstrap-safe)
- **Covered by:** `tests/ci/test-KT-013-bootstrap-safe.sh`

### cap.vm-tests.config-aware

The bpf, ns-time and perf VM tests tell a missing config option from a broken
feature: no BPF socket filter with `CONFIG_NET=n` is a skip, i386 works with
`CONFIG_COMPAT_32BIT_TIME=n`, and a TASK_CLOCK that only moves on ticks is waited
for. A rejected program, a clock error or a dead counter still fails.

- **Delivered by:** KT-010 (config-aware-tests)
- **Covered by:** `tests/ci/test-KT-010-config-aware-tests.sh`

### cap.dev-cycle.claude-context

Claude Code launch context is limited to `CLAUDE.md` plus the core memory files
it `@imports` (`project.md`, `workflows.md`), under a 48 KB budget
(`CLAUDE_CONTEXT_MAX_KB`). Every other `memory/*.md` is reachable on demand
through CLAUDE.md's "Read on demand" table and path-scoped `.claude/rules/*.md`
that point to the right file and section. `scripts/lint-claude-context.sh`
(in `make lint`, pre-push and CI) rejects absolute or missing imports, budget
overruns, unreachable memory files, rules without `paths:`, dead globs, and
pointers to missing files.

- **Delivered by:** KT-008 (claude-context)
- **Covered by:** `tests/ci/test-KT-008-claude-context.sh`

### cap.vm-tests.log-bug-detection

The kernel log checks count a real `BUG:` line and real `ODEBUG:` errors as failures, but not
words that only end in `BUG:` and not a passed `ODEBUG` selftest.

- **Delivered by:** KT-017 (odebug-false-alarm)
- **Covered by:** `tests/ci/test-KT-017-odebug-false-alarm.sh`

### cap.vm-tests.busybox-userland

The test VMs run on a pinned static BusyBox, identical in version and build on
x86_64, i386, arm64 and riscv. Archive and binary are checksum-verified, fetched
on demand without Docker, and a damaged cached binary is replaced. The shell
features VM tests rely on are checked under that binary, and `sleep` works on i386
kernels without 32-bit time syscalls.

- **Delivered by:** KT-011 (busybox-userland)
- **Covered by:** `tests/ci/test-KT-011-busybox-userland.sh`

### cap.vm-tests.toybox-safe

A pass means the check ran, in the shell the VM really uses (Toybox when this was
delivered, BusyBox since KT-011): signals are verified by exit status, the kernel log is
scanned for BUG/Oops from a file (no 64 KB pipe hang), and a foreign namespace is
really entered.

- **Delivered by:** KT-009 (toybox-silent-tests)
- **Covered by:** `tests/ci/test-KT-009-toybox-silent-tests.sh`

### cap.vm-tests.focus

`make focus` tests the areas the kernel lists are working on, on a kernel that shows memory errors,
wrong locking and races between CPUs. `make focus-weekly` does it on the newest kernel and ends with
short feedback: new failures, still failing, fixed since the last run, and what is known about each.
A run that did not test anything says so and never shows an older result.

- **Delivered by:** KT-020 (lkml-focus)
- **Covered by:** `tests/ci/test-KT-020-lkml-focus.sh`

### cap.dev-cycle.lkml-scan

`make lkml-scan` ranks kernel areas by the number of different patches in the locally received
kernel list mails, marks areas without a test and lists new bug reports. "Your hardware" lists the
patches for the devices in `tests/hw/`, with our check for each. The mail is only read.

- **Delivered by:** KT-020 (lkml-focus), KT-021 (hardware-checks)
- **Covered by:** `tests/ci/test-KT-020-lkml-focus.sh`, `tests/ci/test-KT-021-hardware-checks.sh`

### cap.hw.laptop-check

`make laptop-check` tests the devices of the laptop on the running kernel, without root, and compares
with the last check: new, still failing, fixed. A device without its driver is a failure, one that is
not connected is shown as not tested. It never suspends the laptop. Results go to the data repo
without host name and addresses.

- **Delivered by:** KT-021 (hardware-checks)
- **Covered by:** `tests/ci/test-KT-021-hardware-checks.sh`

### cap.patch.rc-check

`make patch-rc` checks own kernel patches on the newest stable-rc: the bug occurs without the
patch, is gone with it, and the patched kernel passes the VM tests. `make patch-rc-status` shows
how many of the three good rcs each patch has. A broken test or a broken rc never counts, for or
against a patch. Own kernel tree, build folder and ccache, so other results stay untouched.

- **Delivered by:** KT-019 (patch-rc-check)
- **Covered by:** `tests/ci/test-KT-019-patch-rc-check.sh`
