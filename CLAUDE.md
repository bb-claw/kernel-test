# CLAUDE.md — kernel-test

## Git Workflow

- **All changes go through a PR** — no direct commits to `main`
- **Branch naming**: `<type>/<kebab-description>` (feat/, fix/, docs/, chore/, ci/, test/)
- **Commit messages**: `<type>[(<scope>)]: <description>` — enforced by `.githooks/commit-msg`
- **Merging**: always merge commits (never squash or rebase); PR title follows the same format
- **Before a PR**: `make all NO_FETCH=1 CONFIGS=tinyconfig`; for `tests/` changes: `make all NO_FETCH=1`

---

## Overview

Bash harness for testing Linux release-candidate kernels: build under multiple config profiles, boot in QEMU/KVM with a minimal BusyBox initramfs, run tests inside the VM, write HTML/text report.

- **Entry point**: `Makefile` — all commands via `make <target> [VAR=value]`
- **Language**: Bash for all harness scripts (`set -euo pipefail`); POSIX sh for VM test scripts
- **Archs**: x86_64, i386 (KVM); arm64, riscv (TCG — slower, 1 G RAM, `TIMEOUT×2`)
- **Userland**: BusyBox 1.38.0 static binary in cpio initramfs (version and checksums pinned in `lib/busybox-pins.sh`)
- **Data**: builds in `build/`, reports in `DATA_REPO/reports/` (default `~/git/kernel-test-data/`)

---

## Key Commands

```sh
make fetch                                     # fetch latest kernel for this clone (preset-aware)
make all NO_FETCH=1                            # full pipeline: build + boot + test + report
make all NO_FETCH=1 NO_BUILD=1 CONFIGS=tinyconfig  # fast iteration: repack + re-run tests only
make monitor                                   # live KPI dashboard (run in a separate terminal during make all); shows active builds/tests, -j, cc1/load/mem, live cache hit%, delta vs last run
make smoke                                     # quick sanity: tinyconfig kunitconfig, all archs
make ns-smoke                                  # namespace smoke: tinynsconfig kunitnsconfig
make ns-full                                   # namespace full: defnsconfig tinynsconfig kunitnsconfig randdefnsconfig rand500nsconfig
make focus                                     # KT-020: focusconfig (KASAN, lock checker, 2 CPUs) + tests 510-560; known kernel bugs FAIL, reason in tests/focus-checks.txt
make focus-weekly                              # fetch newest + focus + lkml-scan (LKML_MAILDIRS in local.mk) + short feedback; make focus-feedback shows it again; make laptop-check: laptop devices on the running kernel (KT-021)
make extended                                  # perf-build first, then full + ns-full; all phases run even on partial failure; second report.sh pass merges both into one 10-config summary.txt
make preflight                                 # validate host compiler, cross-compilers, QEMU binaries, disk space; auto-runs at make build
make lint                                      # Tier 1 CI: shellcheck, inventory, sizes, PR title
make verify-traceability                       # check story CAP ids ↔ docs/CAPABILITIES.md ↔ test file pointers
make ci-test                                   # Tier 2 CI: tests/ci/test-*.sh suite
make ci                                        # full GitHub Actions pipeline locally: lint → programs → ci-test (no i386)
make dev-test                                  # branch gate: ≤6 min, >70% of 52 decision paths; SEED=N replays, BUDGET=N cap
make hook-dev-test                             # toggle dev-test in .githooks/pre-push (opt-in; run again removes)
make bug-hunt                                  # Claude Code bug hunt: find 3 high-severity bugs; results in bug-hunt/ (requires claude CLI)
make bootstrap                                 # install deps, download BusyBox, activate git hooks
make ccache-init                               # create/configure ~/git/kernel-test-ccache/ (30G); run once after bootstrap; safe to re-run, but resets the hit statistics
make ccache-status                             # show active CCACHE_DIR + --show-stats
make install CONFIGS=localconfig ARCHS=x86_64  # deploy to /boot as vmlinuz-kt-localconfig-<label>-<version>-x86_64 (e.g. 7.2.13-rc2); writes /etc/grub.d/06_kernel-test
make install-fast CONFIGS=localconfig ARCHS=x86_64  # bisect shortcut: copy bzImage only; skips mkinitcpio/grub-mkconfig; fails if target file absent
make install-fast CONFIGS=localconfig ARCHS=x86_64 BOOT_SUFFIX=kt-localconfig-stable-rc-7.2.13-rc3-x86_64  # explicit target for bisect (version mismatch between source and installed kernel)
make list-kernels                              # read-only: every kernel, owner, state, running/GRUB default, uninstall plan
make uninstall [KEEP=5] [DRY_RUN=1] [YES=1]    # keep newest 5 kt kernels (running counted); remove debris + unowned /lib/modules; BOOT_SUFFIX=/KVER= for one
make info                                      # show currently checked-out kernel
make diff                                      # diff latest vs previous run
make baseline [RUN=<dir>] [BASELINE_SERIES=1]  # pin a reference run per label: reports/baseline-<label>[-<series>]
make kconfig-check SUBSYSTEM=<name>            # static Kconfig dependency analysis
make bisect CONFIG_FILE=<path>                 # binary-search a failing archived config
make verify-patch FILES=... [BASE=<ref>]       # build-test a patch across arches and compilers
make patch-rc [TOPIC=] [SERIES=] [FORCE=1]     # check own patches on the newest stable-rc; make patch-rc-status: "x of 3 good rcs"
make hw-bootstrap [DRY_RUN=1]                  # install hardware test infra (needs sudo)
make hw-deploy                                 # copy kernel+initramfs+DTB to TFTP_DIR
make hw-test BOARD_TTY=/dev/ttyUSB0           # serial capture on real board (≡ make test)
make hw-power-cycle                            # optional: board off/on through a Shelly (HW_SHELLY=<ip> in local.mk; docs/specs/hw-shelly-setup.md)
make hw BOARD_TTY=/dev/ttyUSB0                # build → hw-deploy → hw-test → report
make perf-build                                # build tools/perf from KERNEL_TREE; NO_PERF_BUILD=1 to skip
```

### Fetch modes (per-clone preset)

| Clone dir | `make fetch` does |
|---|---|
| `kernel-test` | latest `v*-rc*` tag via `git ls-remote --depth=1` |
| `kernel-test-stable` | latest `vX.Y.*` tag (`STABLE_RELEASE=X.Y` set by preset) |
| `kernel-test-stable-rc` | `git fetch origin linux-X.Y.y` + `git reset --hard FETCH_HEAD` |
| `kernel-test-stable-rc-7.1` | same — pinned to `linux-7.1.y` via preset |
| `kernel-test-stable-rc-7.2` | same — pinned to `linux-7.2.y` via preset |
| `kernel-test-next` | **error** — use `make fetch-next` (linux-next has no rc tags) |

---

## Code Quality Gates

Pre-push hook enforces all of the following — fix before pushing:

- **shellcheck** on all tracked `.sh` files
- **executable bit** on all `tests/**/*.sh`
- **test-inventory coverage** — every `tests/custom/*.sh` name in `memory/test-inventory.md`
- **secret scan** — every pushed commit; the PR check repeats it and decides (`memory/code-quality.md`)
- **design doc** — `docs/plans/<slug>-plan.md` required for `feat/*` and `fix/*` branches
- **memory files ≤ 150 lines** — `memory/*.md` (except `MEMORY.md`)
- **CLAUDE.md ≤ 200 lines** — this file

---

## VM Test Script Rules

VM tests run under BusyBox sh (ash). `tests/ci/test-KT-011-busybox-userland.sh` checks what
they may rely on: `$!`, `wait`, `trap`, `elif`, `if out=$(cmd)`, `command -v`, `awk`. Rules:

- **POSIX sh** — no arrays or other bash-only features; prefer `[ ]` over `[[ ]]`
- **Never `cmd < /proc/self/...`** — the shell opens the file before `cmd` starts, so `cmd` reads a dead process; use `/proc/$$/...`
- **Builtins do not fork** — `true`, `echo`, `printf`, `kill`, `[` run inside the shell; use `/bin/true` etc. to exercise fork/exec
- **i386 `sleep` is our own helper** (`syscall-tests sleep`); the BusyBox one returns 0 without sleeping when `CONFIG_COMPAT_32BIT_TIME=n`
- **A skip must be visible** — print `skip: <reason>`; never let a missing tool look like a pass
- See `memory/code-quality.md` for the details and the pattern template

---

## How to Add a Test

1. Create `tests/custom/NNN_my-test.sh` (3-digit slot, leave gaps: 010, 020, …); **next slot: 570_**
2. `exit 0` = pass; non-zero = fail; print `ok: msg` / `FAIL: msg` / `skip: msg`
3. Harness injects all `tests/custom/*.sh` into the initramfs and runs them sequentially in the VM
4. Stage both the script and the updated `memory/test-inventory.md` — pre-commit enforces this
5. If the test gates on a config capability (ns, watchdog, perf, arena): check the matching `/tests/<feature>-enabled` marker as the *first* guard (written by `lib/initramfs.sh` at build time); runtime probing is the second guard (double-guard pattern)
6. If the test needs C code: add a subdir under `tests/programs/` (see `perf-event/` or `arena-test/` as patterns); add build + copy steps to `lib/bootstrap.sh` and `lib/initramfs.sh`; add a skip guard in the shell script for the absent-binary case

---

## What NOT To Do

- No Python, Go, or non-shell dependencies without explicit approval
- No root required for build steps (only QEMU via KVM group membership)
- No hardcoded paths — use `KERNEL_TREE`, `BUILD_DIR`, `REPORT_DIR` variables
- No build artifacts, ccache, or reports committed — all gitignored
- Never write to the kernel source tree — all build artifacts go under `build/`
- Never send email or post to LKML — write a draft file, the user sends it
- No kernel patch work in `KERNEL_TREE` — use a branch in `~/git/linux-dev` (see `memory/patch-workflow.md`)

---

## Memory Files

@memory/project.md
@memory/workflows.md

### Read on demand

The files below are **not** loaded at launch (`@imports` are, and cost context in every
session). Read the matching one first; `.claude/rules/` repeats the pointer when you open
a matching path. `make lint` checks this table, the rules and the launch budget.

| Read | Before you |
|---|---|
| `memory/code-quality.md` | edit any script (VM test + bash pitfalls), change a hook, or open a PR (review checklist) |
| `memory/test-inventory.md` | add, rename or remove a VM test |
| `memory/config-profiles.md` | touch `configs/`, `presets/` or a profile in `lib/build.sh` |
| `memory/patch-workflow.md` | write, verify or review a kernel patch |
| `memory/codebase-analysis.md` | navigate the C sources (`tests/ns`, `tests/programs`) with codegraph, or check rtk savings |
