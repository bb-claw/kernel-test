# Changelog

All notable changes to kernel-test are documented in this file.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/); this
project does not use semantic versioning strictly, but `VERSION` is bumped on
every shipped story per the shepherd dev-cycle contract (SH-019).

Convention: entries accrue under `## [Unreleased]` and are stamped to a
`## [vX.Y.Z]` heading at release time (shepherd fleet "batching" camp — see
`scripts/verify-changelog.sh`, SH-063).

## [Unreleased]

### Added

- KT-003: fleet-standard `make verify-changelog` target (SH-063) wired into
  `check-docs`, so a missing/stale `CHANGELOG.md` entry now blocks the same
  gate as the plan-doc and INDEX-status checks.

### Fixed

- KT-004: hardened the SH-029 `ci-release-promote` step (now
  `scripts/ci-release-promote.sh`). A `main` push rejected by the branch
  ruleset is diagnosed with the concrete bypass-list remedy, the `dev`
  checkout is always restored, and the tag is created only after `main` is
  accepted — so a rejected promote no longer strands a local tag that blocks
  the next retry (`cap.dev-cycle.ci-release-promote`). The one-time GitHub
  ruleset bypass edit is documented in the KT-004 story/plan.

## [0.1.16]

### Added

- KT-002: `make tidyup` — cron-safe, age-filtered disk reclaim for `build/`
  and local `cache/` ccache fallback, always preserving the pinned Toybox
  binaries (`cap.maint.tidyup`). Lowered the shared ccache cap 75G → 30G.

### Fixed

- KT-001: reverted the Toybox pin from 0.8.15 to 0.8.14 — 0.8.15 deadlocked
  `030_check-dmesg` on every `kunitconfig` VM boot (its `sh` pipe hangs on
  output over ~64 KB, which KUnit's KTAP log always exceeds).
