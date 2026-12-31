# Changelog

All notable changes to kernel-test are documented in this file.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/); this
project does not use semantic versioning strictly, but `VERSION` is bumped on
every shipped story per the shepherd dev-cycle contract (SH-019).

Convention: entries accrue under `## [Unreleased]` and are stamped to a
`## [vX.Y.Z]` heading at release time (shepherd fleet "batching" camp — see
`scripts/verify-changelog.sh`, SH-063).

## [Unreleased]

### Security

- Update of `scripts/secret-scan.sh`: it now refuses a `.gitleaks.toml` that has lost the built-in rules. Without
  `useDefault = true` gitleaks has no rules, and every scan said "clean". Shepherd is repinned to `v0.13.6-rc17`.
- Secret gate from shepherd SH-075 (`scripts/secret-scan.sh`). The old pre-push hook ran `gitleaks --staged`, and nothing is
  staged at push time, so a committed secret passed. Now every pushed commit and every commit of a PR is scanned, and the
  nightly scans the full history, also when its tests fail. Shepherd is repinned to `v0.13.6-rc16`, whose fix agent may not edit the gate's files.
- `make bootstrap` also turns on the git hooks of the data repo. Its pre-push hook scans for secrets: that repo is public
  and gets direct pushes, so no PR check covers it.

### Added

- KT-021, part 1: `make laptop-check` tests the laptop's devices on the running kernel, without root and without
  suspending it, and stores the result in the data repo. `make lkml-scan` lists the patches for our hardware
  (`tests/hw/`). The checks for the VisionFive 2 come in part 2.
- KT-020: `make focus` tests the five areas with the most relevant changes on the kernel lists: TCP/MPTCP, io_uring,
  mounts/overlayfs/pidfd, tty and perf. The new profile `focusconfig` has KASAN, the lock checker and 2 CPUs; VM tests
  510 to 560 run only there. Known kernel bugs fail, with a link. `make focus-weekly` fetches the newest kernel first and
  ends with short feedback. `make lkml-scan` ranks kernel areas by the received list mails.
- KT-019: `make patch-rc` checks own kernel patches on the newest stable-rc (bug without the patch, no
  bug with it, VM tests pass) and stores the result in the data repo. `make patch-rc-status` shows how
  many of the three good rcs each patch has. It only informs.
- KT-018: optional power cycle of the test board through a Shelly. With `HW_SHELLY` set, `make hw`,
  `hw-full` and `hw-test` switch the board off and on before the test; `make hw-power-cycle` does
  only that. Off by default. Setup: `docs/specs/hw-shelly-setup.md`.

### Fixed

- `make verify-traceability` really checks the capability ids in the stories. It read only the title line of section 9, so
  a missing or misspelled id always passed.
- `scripts/secret-scan.sh` no longer prints `tr: write error: Broken pipe` in CI and some hooks. The scan results were
  right. Shepherd is repinned to `v0.13.6-rc18`.
- `make hook-dev-test` had no effect: it put its block behind the final `exit` of the pre-push hook. Now `dev-test` runs
  before a push, if the other checks passed, and a failure blocks the push. Still off unless you turn it on.
- `make report` commits the report also without network, for example while the laptop is on the
  Shelly's Wi-Fi. It stopped at `git pull` and left the report uncommitted.
- `make hw-test` stops before the board reset if another program, such as `picocom`, has the serial
  port open. It took part of the board's output, and a run with lost results could still say PASS.

### Changed

- The repository moved from `bb-claw/kernel-test` to `bboortz/kernel-test`. Old URLs redirect. Existing clones:
  `git remote set-url origin https://github.com/bboortz/kernel-test.git`. `kernel-test-data` moved too.
- KT-011: the test VMs run on BusyBox 1.38.0 instead of Toybox 0.8.14, whose unfinished `sh` let
  tests pass without testing. Same static binary release on all four architectures, taken from the
  official BusyBox image over HTTPS (no Docker), pinned by checksum in `lib/busybox-pins.sh`. A
  missing or damaged binary is fetched on demand, so no new `make bootstrap` is needed; `make
  busybox` fetches it ahead of time. i386 gets a `sleep` that works with
  `CONFIG_COMPAT_32BIT_TIME=n`, so the signal and timer tests now run there. `130_fork-exec` now
  really forks 20 times. `TOYBOX_VERSION` and the Toybox shell bans are gone.
- repin shepherd reusable workflows to v0.13.6-rc11 (8c6cbd9).
- repin shepherd reusable workflows to v0.13.6-rc12 (7d8db30).
  From this version on, the pin also selects shepherd's scripts.
- repin shepherd reusable workflows to v0.13.6-rc13 (0c524c4).
  Closes ways for a crafted fix diff to run code after the sandbox or get past the file and size limits (bboortz/shepherd#96).
- repin shepherd reusable workflows to v0.13.6-rc14 (af454e3).
  The auto-merge gates now judge an agent PR from trusted data: only version changes of npm packages
  already in use can merge on their own, everything else needs a human (bboortz/shepherd#99).
- KT-008: Claude Code context diet. `CLAUDE.md` now imports only `memory/project.md` and
  `memory/workflows.md`; the other memory files are read on demand, via a "Read on demand" table and
  path-scoped `.claude/rules/` (bash, VM tests, C programs, configs) that point to the right file
  and section when a matching path is opened. `@imports` load in full at launch, so this cuts
  per-session project context from 82 KB to 41 KB. The absolute import of a personal file is gone
  (the user-level `CLAUDE.md` loads it). `make lint` gains `scripts/lint-claude-context.sh`: imports
  repo-relative and present, launch context ≤ 48 KB (`CLAUDE_CONTEXT_MAX_KB`), every memory file
  reachable, every rule path-scoped, with live globs and existing pointers.
- The run listings in `lib/diff.sh`, `lib/warnings.sh`, `lib/report.sh` and
  `scripts/migrate-reports.sh` lose their `! -name baseline` / `! -name warnings-baseline`
  filters. Those names are only ever symlinks, which `find -type d` already skips. The KT-007
  and migrate-reports tests now fail if a listing stops skipping them. No change in behaviour.

### Added

- Reports of real-board runs (`make hw`, `hw-full`, or `hw-test` + `report`) name the board in a
  `Hardware:` line below `Host:`, e.g. `StarFive VisionFive 2 v1.2A, booted via U-Boot/TFTP`. The
  model comes from the kernel's boot log. QEMU-only reports do not change.
- release v0.1.24: bump VERSION so `ci-release` can promote dev → main
  (v0.1.23 is tagged). Ships KT-005 (`make uninstall` / `list-kernels`),
  KT-006 (report run pairing), KT-007 (per-label baselines) and KT-008
  (Claude context diet) to `main`, and so to the hetzner-staging pipelines.
- KT-005: `make uninstall` removes installed kernel-test kernels completely
  (image, initramfs, System.map, preset, conf, `/lib/modules`, DKMS); with no
  target it keeps the newest `KEEP=5` (running kernel counted) and removes
  orphaned/half-removed installs and unowned leftover module dirs. Plan +
  `[y/N]` prompt, `YES=1`, `DRY_RUN=1`. `make list-kernels` gives a read-only
  overview of every kernel with the uninstall plan.

- release v0.1.22: bump VERSION so `ci-release` can promote dev → main; the
  v0.1.21 run failed because its tag already existed, and the promote gate
  requires a fresh VERSION on dev before releasing.
- release v0.1.21: exercise the `ci-release` self-promote path (KT-004) to
  confirm the automated FF-push dev → main + tag now succeeds via the Actions
  bot, with main requiring only the `patch` check the promoted SHA carries.
- repin shepherd reusable workflows to v0.13.6-rc8 (a115904).
- repin shepherd reusable workflows to v0.13.6-rc10 (cfc330b).
- SH-065/SH-066 fleet commit-tier + check-docs convergence: `COMMIT_STEPS` gains
  `secret-scan-staged` (a fast `gitleaks … --staged` commit gate) and
  `.pre-commit-config.yaml` now wires `make hook-commit` at the `pre-commit`
  stage (the gitleaks framework hook moves to `pre-push` only, as the
  `--no-verify` safety net); `check-docs` gains `verify-traceability` so the
  drift tier fires all three fleet-mandatory gates (traceability + index-status
  + changelog). `shepherd-bump --verify-{precommit,secret-scan,prepush,contract}`
  all pass.
- KT-003: fleet-standard `make verify-changelog` target (SH-063) wired into
  `check-docs`, so a missing/stale `CHANGELOG.md` entry now blocks the same
  gate as the plan-doc and INDEX-status checks.

### Fixed

- `make hw` no longer reports `FAIL` with a config `MISMATCH` for a board run that passed.
  `make hw-deploy` built the device trees with another linker than the kernel, so Kbuild rewrote
  `.config`. They are now built by `lib/build-dtb.sh` with the linker of the kernel build, and a
  failed build is reported.
- KT-017: a kernel that logs `ODEBUG: selftest passed` no longer counts as failed. `030_check-dmesg`,
  `480_snapshot` and `make dmesg` read the end of `ODEBUG:` as `BUG:`. Real `BUG:` lines and real
  `ODEBUG:` errors still fail.
- `make hw` and `make hw-full` no longer test an old kernel after a failed build. They skip the
  board and write the report. `make hw-deploy` fails, and copies nothing, without a successful build.
- `make hw-test` fails with `Wrong kernel` when the board booted another kernel than the one just
  built, e.g. because the TFTP server serves another clone's `tftp/`. Before, the report said `PASS`.
- `make hw` and `make hw-full` build the test programs first, as `make all` does. After a `make
  ci-test` in the same clone, 12 more checks than usual were skipped on the board, and the report
  still said 52/52.
- KT-016: riscv ran only 29 of about 260 KUnit tests, because its defconfig switches the menu off that
  most suites sit below. `kunitconfig` and `kunitrandconfig` now switch it on. The `linear_ranges`
  suite never ran anywhere, because it was requested under a name the kernel does not have. Suites
  missing from a kernel are now named in the build log and in the report.
- KT-015: riscv kernels build again with `ld.lld` and GCC 16. The kernel passes a compiler flag to the
  linker when `RISCV_USER_CFI` is on; `build.sh` now switches the option off for riscv with LLD, until
  the kernel is fixed. The report names the linker of its own builds instead of the first one found in
  `build/`, and arm64/riscv kernels built without `llvm-objcopy` are recorded as `bfd`, not `lld`.
- KT-014: random configs no longer fail because of our VMs. x86 VMs now use `-cpu max`: without KVM,
  kernels with `X86_NATIVE_CPU` or `MATOM` died before the first line of output. `rand500config` no
  longer picks `RCU_REF_SCALE_TEST` and `RCU_SCALE_TEST` (they switch the kernel off in the middle of
  the tests), `REED_SOLOMON_TEST`, on x86 `DEBUG_TEST_DRIVER_REMOVE`, and on riscv 32-bit and
  `BUILTIN_DTB` (no kernel with one of these four ever passed). Options that trigger real kernel bugs
  stay in.
- KT-013: `make bootstrap` no longer breaks running builds. On Debian every run removed the
  arm64 and riscv compilers for a few seconds, because `gcc-multilib` conflicts with them; kernels
  then failed with "Could not find compiler". It now uses `gcc-<N>-multilib`, installs only what is
  missing, never lets apt remove packages, and refuses to change packages during a build. Run as
  root, it gives all files back to the owner of the clone and no longer uses `/root/git`.
  It also installs `curl`, which the BusyBox download needs on a minimal system.
- KT-011: KUnit results inside a suite are counted again (260 instead of 11 on `kunitconfig`).
  BusyBox `dmesg` keeps their indentation, which Toybox had dropped, and the parser skipped
  indented lines. All tests ran, and a failing one still failed its suite; only the numbers in
  the reports of v0.1.26 and v0.1.27 are too low.
- KT-012: `make bisect` and `make kconfig-build` work again. Both were broken since 2026-08-08, when
  the initramfs became per config: bisect blamed the baseline for every boot failure, and
  kconfig-build stopped at once. The minimal config now goes to `DATA_REPO/configs/archive_failed/`.
  Bisect also stops with the real reason when a kernel does not compile, and refuses `TEST_FAIL`
  and `KUNIT_FAIL` configs, which it cannot check.
- `make ccache-init` docs matched neither the cap nor the keys: `CLAUDE.md` gave the old 75G cap (30G
  since `make tidyup`), and `README.md` and the coverage map said it writes `base_dir`. It writes
  `max_size`, `sloppiness` and `compression_level`, and resets the statistics; kernel builds get their
  base directory from `CCACHE_BASEDIR` in `lib/build.sh`. The test now checks all of this.
- KT-009: five VM tests passed or skipped without testing anything, because
  Toybox 0.8.14 `sh` has no `$!` and no `command` builtin. `160_signal` now
  checks the exit status of the signalled process (and no longer eats the
  guest's memory with a busyloop), `360_ns-setns` enters a foreign namespace,
  `130_fork-exec` checks a background child, `030_check-dmesg` scans the kernel
  log and `090_check-clocksource` finds the clocksource. Runs can now fail on a
  BUG or Oops that was missed before. CI bans the unsafe shell features.
- KT-007: per-label baselines. `make baseline` / `make warnings-baseline`
  pinned the last report dir **by name** into one global `reports/baseline`
  link. In the reports dir shared by all six clones that was always the
  newest `stable-rc-*` run, whichever clone ran it, and every label's
  `diff-baseline.txt` / `warnings-diff-baseline.txt` was then computed against
  it. They now pin the newest run of the clone's own label as
  `reports/baseline-<label>` (`RUN=<dir>` pins a given run;
  `BASELINE_SERIES=1` pins `baseline-<label>-<series>` for the 7.1.y/7.2.y
  stable-rc clones), and `report.sh` / `warnings.sh` use only the run's own
  label's pin. A legacy global link is still honoured for runs of its own
  label. `config-archive.sh` no longer indexes baseline links as runs.
- KT-010: `490_bpf`, `350_ns-time` and `400_perf-events` no longer fail on
  healthy kernels: skip with `CONFIG_NET=n`, use `clock_gettime64` on i386
  (`CONFIG_COMPAT_32BIT_TIME=n`), and burn CPU until the perf counter moves.
- KT-006: every run is auto-diffed against the right previous run. The label
  was read back from report dir names with `${dir%%-*}`, so `stable-rc-…`
  became `stable` and `next-…` / `linux-next-…` became `mainline`. The result:
  none of the 409 stable-rc runs had a `diff-prev.txt`, stable runs were
  diffed (tests and warnings) against stable-rc runs, and next runs' warnings
  against mainline. "Previous" is now the newest *earlier* run with the same
  label, read verbatim, same series (major.minor) first, so the 7.1.y / 7.2.y /
  rolling stable-rc clones no longer cross-pair. Bare `make diff` /
  `make warnings` pick the newest run by time instead of by name.
  `report_prev_run` / `report_newest_run` in `lib/common.sh` replace five
  copies of the loop in `report.sh`, `warnings.sh` and `diff.sh`.
- KT-004: hardened the SH-029 `ci-release-promote` step (now
  `scripts/ci-release-promote.sh`) and fixed the `main` ruleset so the
  automated promote succeeds. The ruleset's required status-check context was
  changed from the `pull_request`-only `lint → programs → ci-test` (which a
  merge commit never carries) to `patch` (produced by `ci-patch.yml` on push,
  so the promoted SHA carries it); `dev` still enforces the full gate on PRs.
  The recipe now diagnoses any future rejection loudly, always restores the
  `dev` checkout, and creates the tag only after `main` is accepted — so a
  rejected promote no longer strands a local tag (`cap.dev-cycle.ci-release-promote`).
  Proven end-to-end: `ci-release` promoted `v0.1.18` to `main` via the promote
  step (the first release not landed out-of-band).

### Security

- `shepherd-gates.yml` `resolve-pr`: PR label names and event fields now reach the
  script through `env:` instead of `${{ }}` pasted into `run:`, so a label name
  containing a quote can no longer inject shell into a job that holds the workflow
  token. The label check is now an exact match (a `not-shepherd-agent` label no
  longer counts), and the job runs with `pull-requests: read` only. Synced from
  bboortz/shepherd#98.

## [0.1.16]

### Added

- KT-002: `make tidyup` — cron-safe, age-filtered disk reclaim for `build/`
  and local `cache/` ccache fallback, always preserving the pinned Toybox
  binaries (`cap.maint.tidyup`). Lowered the shared ccache cap 75G → 30G.

### Fixed

- KT-001: reverted the Toybox pin from 0.8.15 to 0.8.14 — 0.8.15 deadlocked
  `030_check-dmesg` on every `kunitconfig` VM boot (its `sh` pipe hangs on
  output over ~64 KB, which KUnit's KTAP log always exceeds).
