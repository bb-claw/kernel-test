# Stories index

Stories follow the format `KT-NNN-<slug>.md`. See `_story-template.md` for the full
format and `_9-questions.md` for the clarification checklist.

A story only moves to `ready` once all 9 questions have concrete answers and at least
one capability id (§9) is named. Plan doc + branch are cut at `ready → in-progress`.

## Status legend

| Status | Meaning |
|---|---|
| `draft` | 9-question pass not yet complete |
| `ready` | All questions answered; waiting for capacity |
| `in-progress` | Branch cut; plan doc exists |
| `shipped` | Merged to main |

## Stories

Column order matches the shepherd-fleet convention (`| ID | Status | Slug | Title |`)
so `scripts/verify-index-status.sh` (SH-056) can diff frontmatter ↔ INDEX.

| ID | Status | Slug | Title |
|----|--------|------|-------|
| KT-001 | shipped | toybox-revert-0814 | Revert Toybox pin to 0.8.14 (0.8.15 hangs VM tests) |
| KT-002 | shipped | tidyup-disk-reclaim | make tidyup: cron-safe disk reclaim that spares Toybox |
| KT-003 | in-progress | verify-changelog | Adopt the fleet-standard make verify-changelog target (SH-063) |
| KT-004 | shipped | ci-release-promote-bypass | Unblock the automated ci-release promote path (main ruleset bypass) |
| KT-005 | shipped | uninstall-kernel | make uninstall / list-kernels: remove installed kernels completely, keep newest 5 |
| KT-006 | shipped | report-run-pairing | Every run is diffed against the right previous run |
| KT-007 | shipped | per-label-baselines | Per-label baselines: make baseline pins reports/baseline-<label> |
| KT-008 | shipped | claude-context | Claude Code launch context: core memory at launch, the rest on demand |
| KT-009 | shipped | toybox-silent-tests | VM tests really test something under Toybox sh |
| KT-010 | shipped | config-aware-tests | VM tests do not fail on healthy kernels with a valid config |
| KT-011 | shipped | busybox-userland | The test VMs run on BusyBox, with a shell that works |
| KT-012 | shipped | bisect-initramfs | make bisect and make kconfig-build work again |
| KT-013 | shipped | bootstrap-safe | make bootstrap can be repeated at any time |
| KT-014 | shipped | bootable-random-configs | Random configs only fail for kernel reasons |
| KT-015 | shipped | riscv-cfi-lld | riscv builds with LLD and GCC 16, and the report names the right linker |
| KT-016 | shipped | riscv-kunit-suites | Every KUnit suite we ask for runs, on riscv too |
| KT-017 | shipped | odebug-false-alarm | A passed ODEBUG selftest is not a kernel bug |
| KT-018 | shipped | shelly-power-cycle | Optional power cycle of the test board through a Shelly |
| KT-019 | shipped | patch-rc-check | Check own kernel patches on three stable-rc releases before sending |
| KT-020 | in-progress | lkml-focus | Test what the kernel lists are working on right now |
| KT-021 | draft | hardware-checks | Test the drivers of the hardware we own (VisionFive 2, laptop) |
