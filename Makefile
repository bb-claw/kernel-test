# kernel-test — Linux -rc kernel test harness
# All commands go through this Makefile.
# Usage: make [target] [VAR=value ...]

# ── Repo preset (auto) + user override ────────────────────────────────────────
# Preset selected by directory name — works immediately after clone, no setup needed.
# NOTE: renaming the clone directory breaks preset detection (no error, variables silently unset).
# local.mk (gitignored) is included after the preset for machine-local overrides.
REPO_DIR := $(notdir $(CURDIR))
-include presets/$(REPO_DIR).mk
-include local.mk

# ── User-settable variables ────────────────────────────────────────────────────
KERNEL_TREE        ?= ../linux
STABLE_KERNEL_TREE ?= ~/git/linux-stable
STABLE_RELEASE     ?=
TAG                ?=

# When STABLE_RELEASE is set, use the stable tree automatically.
ifdef STABLE_RELEASE
override KERNEL_TREE := $(STABLE_KERNEL_TREE)
endif

# Expand leading ~ and resolve to an absolute path so git/shell never see '~'.
# 'override' is required because command-line variables suppress ordinary :=.
override KERNEL_TREE := $(abspath $(patsubst ~%,$(HOME)%,$(KERNEL_TREE)))

# Dedicated data repository — stores reports/, configs/archive_*/, consolidation/.
# Set identically in all presets so every clone writes to the same repo.
# Override per-machine via local.mk (gitignored).
DATA_REPO ?= $(HOME)/git/kernel-test-data
override DATA_REPO := $(abspath $(patsubst ~%,$(HOME)%,$(DATA_REPO)))

ARCHS_ALL     := x86_64 i386 arm64 riscv
ARCHS         ?= $(ARCHS_ALL)
CONFIGS       ?= tinyconfig allnoconfig defconfig kunitconfig kunitrandconfig allmodconfig randconfig rand500config randdefconfig
TIMEOUT       ?= 360
BUILD_TIMEOUT ?= 1800
GCC           ?= gcc
REPORT_DIR    ?= $(DATA_REPO)/reports
V             ?= 0
NO_FETCH        ?= 0
NO_BUILD        ?= 0
NO_PERF_BUILD   ?= 0
NO_CONFIG_CACHE ?= 0
LINUX_NEXT    ?= 0
DMESG_LABEL    ?= mainline
SNAPSHOT       ?= 1
LABEL          ?=
CONFIG_FILE    ?=
SEED_CONFIG    ?=
SUBSYSTEM      ?=
DRIVER         ?=
VERIFY         ?= 0
DRY_RUN        ?= 0
PASS2          ?= 0
SKIP_CFGS      ?=
GATE_CFGS      ?=
CANARY         ?= 0
FILES          ?=
BASE           ?=
COMPILER       ?= both
VERIFY_ARCHS   ?= $(ARCHS)
CLEAN          ?= 0
BOARD_CONFIG   ?= vf2config
BOARD_ARCH     ?= riscv
BOARD_TTY      ?= /dev/ttyUSB0
TFTP_DIR       ?= $(CURDIR)/tftp

# ── ccache tuning ──────────────────────────────────────────────────────────────
# Shared cache: if ~/git/kernel-test-ccache/ exists, all clones (mainline,
# stable, stable-rc) share it.  Cross-tree hits are enabled by per-build
# CCACHE_BASEDIR=$KERNEL_TREE normalization in build.sh.  Falls back silently
# to the local cache/ dir on machines without the shared dir.
# Override SHARED_CCACHE_DIR in local.mk to use a different path.
SHARED_CCACHE_DIR ?= $(HOME)/git/kernel-test-ccache
# Shared-cache cap (used by ccache-init and the shared branch below). 30G keeps
# the combined footprint of all clones bounded on disk-tight hosts; raise in
# local.mk on machines with plenty of space.
SHARED_CCACHE_MAX_SIZE ?= 30G
ifneq ($(wildcard $(SHARED_CCACHE_DIR)),)
CCACHE_DIR      := $(SHARED_CCACHE_DIR)
CCACHE_MAX_SIZE ?= $(SHARED_CCACHE_MAX_SIZE)
CCACHE_SHARED   := 1
else
CCACHE_DIR      := $(CURDIR)/cache
CCACHE_MAX_SIZE ?= 25G
CCACHE_SHARED   := 0
endif
# 1 = enable time_macros sloppiness + zstd compression level 1 + base_dir per build
# 0 = size increase only (no behaviour changes beyond max_size)
CCACHE_TUNE        ?= 1

# ── Preflight thresholds (overridable in local.mk) ────────────────────────────
MIN_BUILD_SPACE_GB ?= 5
MIN_CACHE_SPACE_GB ?= 5

# ── Tidyup (cron-safe disk reclaim) ───────────────────────────────────────────
# make tidyup removes regenerable build/scratch older than TIDY_AGE_DAYS, always
# preserving the pinned BusyBox binaries in cache/.  DRY_RUN=1 previews.
TIDY_AGE_DAYS      ?= 14
# ── Uninstall (KT-005) ────────────────────────────────────────────────────────
# make uninstall keeps the newest KEEP bootable kernel-test kernels (running one
# counted); BOOT_SUFFIX=/KVER= select one kernel; YES=1 skips the [y/N] prompt.
KEEP               ?= 5
YES                ?= 0
# 1 = use ld.lld if present and ≥ kernel minimum (auto-detected by preflight)
# 0 = always use BFD (set in local.mk when LLD causes issues)
USE_LLD            ?= 1

# ── Parallelism controls ──────────────────────────────────────────────────────
# PARALLEL_BUILDS: concurrent kernel builds. Each build's -j is reduced to nproc/PARALLEL_BUILDS
#   (floor 2). Tier-0 base configs (defconfig, tinyconfig, etc.) always complete before tier-1
#   so the sibling config cache remains effective. Override per-machine in local.mk.
PARALLEL_BUILDS    ?= 4
# PARALLEL_VMS: concurrent QEMU VMs. Each VM uses 512M (x86) or 1G (arm64/riscv).
#   4 VMs ≈ 3G RAM peak. Lower to 2 on hosts with <8G RAM. Override per-machine in local.mk.
PARALLEL_VMS       ?= 4

# ── Hardware bootstrap — isolated test network + USB relay ────────────────────
HW_IFACE       ?= eno1
HW_HOST_IP     ?= 192.168.100.1
HW_DHCP_RANGE  ?= 192.168.100.100,192.168.100.200
HW_RELAY       ?= /dev/vf2-relay
# CH340 defaults; override in local.mk for other chips (e.g. CP210x: 10c4/ea60).
# Find your relay's IDs: udevadm info /dev/ttyUSB0 | grep ID_VENDOR_ID\|ID_MODEL_ID
HW_RELAY_VID   ?= 1a86
HW_RELAY_PID   ?= 7523
# Optional: power-cycle the board through a Shelly before each board test (lib/shelly.sh).
# Empty = off, the relay or a manual reset is used. Set per machine in local.mk;
# `make hw HW_SHELLY=` switches it off for one run.
HW_SHELLY          ?=
HW_SHELLY_ID       ?= 0
HW_SHELLY_OFF_SECS ?= 5
HW_SHELLY_NETRC    ?=

# ── Hardware board boot — U-Boot TFTP boot ────────────────────────────────────
# HW_TIMEOUT: serial capture timeout for the board (U-Boot + kernel + tests).
#   Separate from TIMEOUT (QEMU VM); 120s covers U-Boot (~15s) + TFTP + kernel + tests.
HW_TIMEOUT         ?= 120
# HW_PRE_BOOT_TIMEOUT: seconds to wait for U-Boot banner before starting HW_TIMEOUT.
#   Without a relay, the board auto-reboots after each test run; 90s covers one full
#   test cycle (~65s) plus headroom so hw-test always catches a fresh boot.
HW_PRE_BOOT_TIMEOUT ?= 90
# BOARD_DTB: DTB filename (without .dtb) built from the kernel tree and served via TFTP.
#   VF2 v1.2A default; v1.3B users: override to jh7110-starfive-visionfive-2-v1.3b
BOARD_DTB      ?= jh7110-starfive-visionfive-2-v1.2a

# ── Internal variables ─────────────────────────────────────────────────────────
BUILD_DIR := build
CACHE_DIR := cache

# Kernel version: version file written by fetch/checkout; fall back to git then kernel Makefile.
# NOTE: make -s -C KERNEL_TREE kernelversion is intentionally avoided here — it parses the
# full Kbuild machinery and takes 20+ seconds on every make invocation. Direct grep is instant.
KERNEL_VERSION := $(shell \
    { v=$$(cat $(BUILD_DIR)/.kernel-version 2>/dev/null); [ -n "$$v" ] && echo "$$v"; } \
    || git -C "$(KERNEL_TREE)" describe --exact-match HEAD 2>/dev/null \
    || { mf=$(KERNEL_TREE)/Makefile; [ -f "$$mf" ] && { \
        _v=$$(grep -m1 '^VERSION[[:space:]]*='      "$$mf" | sed 's/^[^=]*=[[:space:]]*//;s/[[:space:]]*$$//'); \
        _p=$$(grep -m1 '^PATCHLEVEL[[:space:]]*='   "$$mf" | sed 's/^[^=]*=[[:space:]]*//;s/[[:space:]]*$$//'); \
        _s=$$(grep -m1 '^SUBLEVEL[[:space:]]*='     "$$mf" | sed 's/^[^=]*=[[:space:]]*//;s/[[:space:]]*$$//'); \
        _e=$$(grep -m1 '^EXTRAVERSION[[:space:]]*=' "$$mf" | sed 's/^[^=]*=[[:space:]]*//;s/[[:space:]]*$$//'); \
        [ "$${_s:-0}" -eq 0 ] && printf 'v%s.%s%s' "$$_v" "$$_p" "$$_e" \
                               || printf 'v%s.%s.%s%s' "$$_v" "$$_p" "$$_s" "$$_e"; }; } \
    || git -C "$(KERNEL_TREE)" rev-parse --short HEAD 2>/dev/null \
    || echo unknown)

# Configs that are built but not booted:
#   allmodconfig    — boot impractical: sanitizers + built-in self-tests take 100+ s; modules not in initramfs
#   randconfig      — random config, boot result unpredictable; value is in build coverage
# kunitrandconfig is booted: defconfig base is bootable; KUnit emits KTAP to serial; KUNIT_PASS/FAIL tracked.
BUILD_ONLY_CONFIGS := allmodconfig randconfig randnsconfig
BOOT_CONFIGS       := $(filter-out $(BUILD_ONLY_CONFIGS),$(CONFIGS))
_BUILD_TOTAL       := $(words $(foreach c,$(CONFIGS),$(foreach a,$(ARCHS),$c-$a)))
_TEST_TOTAL        := $(words $(foreach c,$(BOOT_CONFIGS),$(foreach a,$(ARCHS),$c-$a)))

# Captured once at parse time; ?= prevents sub-makes from recomputing it
# ?= with $(shell) creates a lazy recursive variable — the shell command would
# re-run on every export, giving each sub-process a different timestamp.
# Use ifndef + := so the time is captured once at parse time; sub-makes
# inherit the already-set value from the environment and skip re-evaluation.
ifndef RUN_STAMP
  RUN_STAMP := $(shell date -u +%Y-%m-%dT%H:%M:%SZ)
endif
ifndef _LOG_START
  _LOG_START := $(shell date -u +%s)
endif

# ── Exports (inherited by lib scripts as environment variables) ────────────────
export KERNEL_TREE BUILD_DIR CACHE_DIR CCACHE_DIR CCACHE_MAX_SIZE CCACHE_TUNE MIN_BUILD_SPACE_GB MIN_CACHE_SPACE_GB USE_LLD
export PARALLEL_BUILDS PARALLEL_VMS
export _LOG_START
export ARCHS ARCHS_ALL CONFIGS BOOT_CONFIGS BUILD_ONLY_CONFIGS
export TIMEOUT BUILD_TIMEOUT GCC REPORT_DIR DATA_REPO V RUN_STAMP NO_FETCH NO_BUILD NO_PERF_BUILD NO_CONFIG_CACHE
export STABLE_RELEASE STABLE_KERNEL_TREE STABLE_RC_BRANCH LINUX_NEXT
export LABEL SNAPSHOT
export SEED_CONFIG
export LKML_MAILDIRS DAYS
export SUBSYSTEM DRIVER VERIFY DRY_RUN PASS2 SKIP_CFGS GATE_CFGS CANARY
export FILES BASE COMPILER VERIFY_ARCHS CLEAN BOARD_CONFIG BOARD_ARCH BOARD_TTY TFTP_DIR \
       HW_IFACE HW_HOST_IP HW_DHCP_RANGE HW_RELAY HW_RELAY_VID HW_RELAY_PID \
       HW_SHELLY HW_SHELLY_ID HW_SHELLY_OFF_SECS HW_SHELLY_NETRC \
       HW_TIMEOUT HW_PRE_BOOT_TIMEOUT BOARD_DTB

# ── Shell ─────────────────────────────────────────────────────────────────────
SHELL := /bin/bash

# ── Verbosity ─────────────────────────────────────────────────────────────────
ifeq ($(V),1)
  Q :=
else
  Q := @
endif
MAKEFLAGS += --no-print-directory

# ── Phony targets ─────────────────────────────────────────────────────────────
.PHONY: all smoke full extended focus focus-weekly focus-feedback lkml-scan laptop-check local ns-smoke ns-full fetch fetch-stable fetch-stable-rc fetch-next build programs initramfs test report monitor diff baseline warnings warnings-baseline install install-fast uninstall list-kernels hw-power-cycle dmesg valgrind clean distclean bootstrap busybox hw-bootstrap hooks info checkout config-archive consolidate-index init-data-repo replay kconfig-check kconfig-build bisect canary-patch verify-patch patch-rc patch-rc-status verify-traceability lint lint-context shellcheck-staged hook-commit hook-push check-docs verify-plan-docs verify-index-status verify-changelog ci ci-test dev-test hook-dev-test bug-hunt ccache-init ccache-status tidyup help secret-scan-staged

# ── File-producing rules (dependency tracking) ────────────────────────────────
# Make uses these to auto-build missing or stale artifacts before 'test'.
# build.status depends on the kernel Makefile so a fresh 'make fetch' (which
# updates timestamps in the tree) invalidates old build results automatically.

define _build_rule
build/$(1)-$(2)/build.status: $$(KERNEL_TREE)/Makefile
	$$(Q)lib/build.sh $(1) $(2)
endef
$(foreach c,$(CONFIGS),$(foreach a,$(ARCHS),$(eval $(call _build_rule,$(c),$(a)))))

# initramfs depends on build.status so it auto-rebuilds after each kernel build.
# Per-(config,arch) so the watchdog-enabled marker can reflect the actual .config.
define _initramfs_rule
build/initramfs-$(1)-$(2).cpio.gz: build/$(1)-$(2)/build.status
	$$(Q)lib/initramfs.sh $(1) $(2)
endef
$(foreach c,$(BOOT_CONFIGS),$(foreach a,$(ARCHS),$(eval $(call _initramfs_rule,$(c),$(a)))))

# ── Setup ─────────────────────────────────────────────────────────────────────

bootstrap:
	$(Q)lib/bootstrap.sh "$(ARCHS)" "$(DATA_REPO)"

# Download the pinned, checksum-verified BusyBox for each arch (lib/busybox-pins.sh).
# The initramfs step does this on demand; run it before going offline.
busybox:
	$(Q)CACHE_DIR=$(CACHE_DIR) lib/download-busybox.sh $(ARCHS)

# ccache-init: create and configure the shared ccache directory.
# Idempotent — safe to re-run after resizing or migration.
# After running: point all clones at the same dir by keeping SHARED_CCACHE_DIR
# at its default ($(HOME)/git/kernel-test-ccache) — no local.mk changes needed.
ccache-init:
	@mkdir -p $(SHARED_CCACHE_DIR)
	@CCACHE_DIR=$(SHARED_CCACHE_DIR) ccache --set-config=max_size=$(SHARED_CCACHE_MAX_SIZE)
	@CCACHE_DIR=$(SHARED_CCACHE_DIR) ccache --set-config=sloppiness=time_macros
	@CCACHE_DIR=$(SHARED_CCACHE_DIR) ccache --set-config=compression_level=1
	@CCACHE_DIR=$(SHARED_CCACHE_DIR) ccache --zero-stats
	@bash lib/mklog.sh "[ccache-init] shared cache: $(SHARED_CCACHE_DIR) ($(SHARED_CCACHE_MAX_SIZE))" 2>/dev/null || true
	@bash lib/mklog.sh "[ccache-init] cross-tree hits via CCACHE_BASEDIR env var set per-build in build.sh" 2>/dev/null || true
	@bash lib/mklog.sh "[ccache-init] run 'make monitor' during builds to see live cache stats" 2>/dev/null || true

# ccache-status: print active CCACHE_DIR (shared or local fallback).
# Used by CI tests and for quick human inspection.
ccache-status:
	@printf 'CCACHE_DIR=%s\nCCACHE_MAX_SIZE=%s\n\n' "$(CCACHE_DIR)" "$(CCACHE_MAX_SIZE)"
	@CCACHE_DIR=$(CCACHE_DIR) ccache --show-stats 2>/dev/null || true

# hw-bootstrap: set up host infrastructure for hardware board testing.
# Installs dnsmasq (DHCP+TFTP on HW_IFACE), systemd-networkd static-IP config
# (ConfigureWithoutCarrier=yes; /24 hardcoded), NetworkManager unmanaged rule
# (written only when NM is active — prevents NM from stripping the static IP on
# carrier events), USB relay udev rule (group=dialout on Debian/Fedora, uucp on
# Arch), and creates TFTP_DIR.  Needs sudo; idempotent.
# Separate from 'make bootstrap' — QEMU-only machines (Hetzner) never run this.
# DRY_RUN=1: print what would be done without writing files or installing packages.
hw-bootstrap:
	$(Q)DRY_RUN=$(DRY_RUN) lib/hw-bootstrap.sh \
	    "$(TFTP_DIR)" "$(HW_IFACE)" "$(HW_HOST_IP)" "$(HW_DHCP_RANGE)" \
	    "$(HW_RELAY_VID)" "$(HW_RELAY_PID)"

# Initialise kernel-test-data/ from scratch (one-time; prefer bootstrap which also pulls).
init-data-repo:
	$(Q)scripts/init-data-repo.sh "$(DATA_REPO)"

# ── CI quality gates ──────────────────────────────────────────────────────────

# Tier 1: fast static checks (shellcheck, bash -n, memory sizes, inventory,
# design-doc, PR title). Runnable locally; PR-title check skipped when not in CI.
lint: lint-context
	$(Q)scripts/ci-lint.sh

# Bidirectional traceability: story CAP ids ↔ docs/CAPABILITIES.md ↔ test files.
verify-traceability:
	$(Q)scripts/verify-traceability.sh

# Context-size enforcement only — fast subset of lint for quick local checks.
lint-context:
	$(Q)scripts/lint-context.sh
	$(Q)scripts/lint-claude-context.sh

# Tier 2: fixture-based harness self-tests. Does not build kernels or run QEMU.
# 'make test' already targets the kernel VM tests — this target is separate.
ci-test:
	$(Q)scripts/ci-run-tests.sh

# ── SH-042 — fleet-wide hook-commit / hook-push tier wrappers ─────────────────
# Each tier name means the same thing on every fleet repo; step contents stay
# repo-native (kernel-test's COMMIT_STEPS = shellcheck-staged + secret-scan-staged;
# PUSH_STEPS = lint + check-docs). Budgets: hook-commit ~15 s, hook-push ~20 s
# bound). The heavy ci-test acceptance suite runs server-side in ci-branch
# (BRANCH_STEPS), not on pre-push.
# See shepherd docs/plan/IDEAS-dev-workflow-contract-v3.md Layer 3 for mapping.

COMMIT_STEPS ?= shellcheck-staged secret-scan-staged
PUSH_STEPS   ?= lint check-docs

hook-commit: $(COMMIT_STEPS)
hook-push:   $(PUSH_STEPS)

# ── SH-055 — fleet-wide check-docs wrapper ────────────────────────────────────
# Fleet-uniform entry point: `make check-docs` means the same thing in every
# managed repo. Kernel-test's body is `verify-plan-docs` + `verify-index-status`
# — two tiny verifiers that mirror the plan-doc rule in .githooks/pre-push and
# catch INDEX.md ↔ frontmatter drift respectively. Shepherd refs: PR #58
# (SH-055 wrapper), PR #59 (SH-056 index-status).

verify-plan-docs:
	@bash scripts/verify-plan-docs.sh

verify-index-status:
	@scripts/verify-index-status.sh

# verify-changelog: SH-063 fleet-standard CHANGELOG freshness check.
# PASS when VERSION is documented via a stamped '## [vX]' heading or a
# non-empty '## [Unreleased]' section. Bypass: SKIP_CHANGELOG=1.
verify-changelog:
	@sh scripts/verify-changelog.sh

check-docs: verify-traceability verify-plan-docs verify-index-status verify-changelog

# secret-scan-staged (SH-065) — the COMMIT_STEPS member. Scans only STAGED
# content so the commit gate stays fast (<=15 s) and blocks a secret before it
# enters a commit. Commit-stage secret coverage lives here; pushed
# commits are scanned by the pre-push hooks and by ci-branch (SH-075). Fails closed
# if gitleaks is absent. Enforced with the pre-push hook by
# `shepherd-bump --verify-secret-scan`.
secret-scan-staged:
	@scripts/secret-scan.sh staged

.PHONY: secret-scan
# secret-scan (SH-075): gitleaks scan of the full history. Heavy: 2 min on 16 threads. Own step in
# ci-nightly.yml, so that a red test does not hide a finding.
secret-scan:
	@scripts/secret-scan.sh full

# shellcheck only the staged *.sh files — no-op when nothing shell is staged.
# Keeps hook-commit within the ~15 s budget by scoping to the diff.
shellcheck-staged:
	@files=$$(git diff --cached --name-only --diff-filter=ACM | grep '\.sh$$' || true); \
	if [ -n "$$files" ]; then \
	    echo "[shellcheck-staged] $$files"; \
	    shellcheck $$files; \
	else \
	    echo "[shellcheck-staged] no staged *.sh files — skipping"; \
	fi

# Mirror the GitHub Actions pipeline locally: lint → programs → ci-test.
# i386 excluded — gcc-multilib conflicts with aarch64/riscv cross-compilers on Ubuntu.
ci: lint
	$(MAKE) programs ARCHES="x86_64 arm64 riscv"
	$(MAKE) ci-test

# ≤6-minute branch verification gate: fixed core (lint + C build + 13 CI tests +
# tinyconfig/defconfig/localconfig VM smokes) + random weighted draw.
# Covers >70% of 41 identified decision paths every run.
# SEED=N makes the random selection reproducible; BUDGET=N overrides the 300s soft cap.
dev-test:
	@SEED="$(SEED)" BUDGET="$(BUDGET)" scripts/dev-test.sh

# Toggle dev-test in .githooks/pre-push (per-machine opt-in).
# Running this target a second time removes what it added.
hook-dev-test:
	@scripts/hook-dev-test.sh

# Bug hunt: invoke Claude Code to find 3 high-severity bugs (read-only; results in bug-hunt/).
# Requires the claude CLI (https://claude.ai/code). Override: MAX_MINUTES=30 MAX_TURNS=80.
bug-hunt:
	$(Q)MAX_MINUTES="$(MAX_MINUTES)" MAX_TURNS="$(MAX_TURNS)" scripts/bug-hunt.sh

hooks:
	@git config core.hooksPath .githooks
	@echo "[hooks] Git hooks activated (pre-commit, commit-msg, pre-push)"

# ── Kernel tree inspection ────────────────────────────────────────────────────

# Show the current tag/commit checked out in KERNEL_TREE.
info:
	@printf 'Kernel tree:  %s\n' "$(KERNEL_TREE)"
	@printf 'HEAD commit:  %s\n' \
	    "$$(git -C "$(KERNEL_TREE)" rev-parse HEAD 2>/dev/null || echo '(git error — is KERNEL_TREE set?)')"
	@tag=$$(git -C "$(KERNEL_TREE)" describe --exact-match HEAD 2>/dev/null) \
	    && printf 'Tag (git):    %s\n' "$$tag" \
	    || printf 'Tag (git):    (not a tagged commit)\n'
	@mf="$(KERNEL_TREE)/Makefile"; \
	if [[ -f $$mf ]]; then \
	    _ver=$$(grep -m1 '^VERSION[[:space:]]*='      "$$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]'); \
	    _pl=$$(grep  -m1 '^PATCHLEVEL[[:space:]]*='   "$$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]'); \
	    _sl=$$(grep  -m1 '^SUBLEVEL[[:space:]]*='     "$$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]'); \
	    _ev=$$(grep  -m1 '^EXTRAVERSION[[:space:]]*=' "$$mf" | sed 's/^[^=]*=[[:space:]]*//' | tr -d '[:space:]'); \
	    [[ $${_sl:-0} -eq 0 && $$_ev == -rc* ]] \
	        && kmv="v$${_ver}.$${_pl}$${_ev}" \
	        || kmv="v$${_ver}.$${_pl}.$${_sl}$${_ev}"; \
	    printf 'Tag (Makefile): %s  (VERSION=%s PATCHLEVEL=%s SUBLEVEL=%s EXTRAVERSION=%s)\n' \
	        "$$kmv" "$$_ver" "$$_pl" "$$_sl" "$$_ev"; \
	else \
	    printf 'Tag (Makefile): (Makefile not found)\n'; \
	fi
	@[[ -f $(BUILD_DIR)/.kernel-version ]] \
	    && printf 'Version file: %s\n' "$$(cat $(BUILD_DIR)/.kernel-version)" \
	    || printf 'Version file: (not set — run: make fetch / make fetch-stable / make fetch-stable-rc  or  make checkout TAG=)\n'
	@printf 'Data repo:    %s%s\n' "$(DATA_REPO)" \
	    "$$([ -d "$(DATA_REPO)" ] && echo '' || echo '  ← MISSING: run make bootstrap')"

# Fetch and checkout a specific tag or commit. Usage: make checkout TAG=v7.2-rc2
checkout:
	$(if $(TAG),,$(error TAG is required — usage: make checkout TAG=v7.2-rc2))
	$(Q)lib/checkout.sh "$(TAG)"

# ── Convenience targets ───────────────────────────────────────────────────────

# presets/<dir>.mk supplies repo-specific params (STABLE_RELEASE, KERNEL_TREE, LABEL, GCC, …).
smoke:
	+@$(MAKE) all NO_FETCH=1 CONFIGS="tinyconfig kunitconfig"

full:
	+@$(MAKE) all NO_FETCH=1 CONFIGS="defconfig tinyconfig kunitconfig randdefconfig rand500config"

# Namespace regression smoke test: mirrors 'smoke' (kunit + tiny) with ns-variant configs.
# Requires prior 'make bootstrap' to have built the ns-* test binaries.
ns-smoke:
	+@$(MAKE) all NO_FETCH=1 CONFIGS="tinynsconfig kunitnsconfig"

# Namespace full test: mirrors 'full' with ns-variant configs.
# Base configs first so sibling reuse fires within a single make ns-full call.
ns-full:
	+@$(MAKE) all NO_FETCH=1 CONFIGS="defnsconfig tinynsconfig kunitnsconfig randdefnsconfig rand500nsconfig"

# Complete verification: full + ns-full (10 configs). Sequential so ns-variant builds
# benefit from ccache populated by full. Intended for Hetzner staging automation.
extended:
	+@rc=0; \
	 $(MAKE) perf-build || rc=$$?; \
	 $(MAKE) full       || rc=$$?; \
	 $(MAKE) ns-full    || rc=$$?; \
	 exit $$rc

# Tests for what the kernel lists are working on (KT-020): KASAN, lock checker, 2 CPUs.
# x86_64 only unless ARCHS= is given: emulated architectures are very slow with KASAN.
FOCUS_ARCHS = $(if $(findstring command,$(origin ARCHS)),$(ARCHS),x86_64)
focus:
	+@rc=0; $(MAKE) all NO_FETCH=1 CONFIGS=focusconfig ARCHS="$(FOCUS_ARCHS)" || rc=$$?; \
	 printf '\n'; scripts/focus-feedback.sh --stamp "$(RUN_STAMP)" || true; exit $$rc

# Once a week: newest kernel, focus tests, list ranking; the feedback comes last.
focus-weekly:
	+@$(MAKE) $(if $(filter 1,$(LINUX_NEXT)),fetch-next,fetch) \
	    || { echo "NOT TESTED: the newest kernel could not be fetched"; exit 2; }; \
	 rc=0; $(MAKE) all NO_FETCH=1 CONFIGS=focusconfig ARCHS="$(FOCUS_ARCHS)" || rc=$$?; \
	 printf '\n════════ Weekly feedback ════════\n\n'; scripts/lkml-scan.sh || true; \
	 printf '\n'; scripts/focus-feedback.sh --stamp "$(RUN_STAMP)" || true; exit $$rc

# Feedback of the newest focus run again (read-only).
focus-feedback:
	$(Q)scripts/focus-feedback.sh

# Rank kernel areas by the patches on the subscribed lists (read-only). DAYS=14
lkml-scan:
	$(Q)scripts/lkml-scan.sh

# Devices of the laptop on the running kernel (KT-021); no root, never suspends. NO_STORE=1 only shows.
laptop-check:
	$(Q)NO_STORE="$(NO_STORE)" scripts/laptop-check.sh

# Daily-driver build: localconfig x86_64 only (uses /proc/config.gz; no BUILD_TIMEOUT).
local:
	+@$(MAKE) all NO_FETCH=1 CONFIGS=localconfig ARCHS=x86_64 BUILD_TIMEOUT=0

# VisionFive 2 (StarFive JH7110) QEMU build: vf2config riscv only.
vf2:
	+@$(MAKE) all NO_FETCH=1 CONFIGS=vf2config ARCHS=riscv

# ── Hardware board targets ─────────────────────────────────────────────────────
# hw-deploy: copy kernel + initramfs to TFTP_DIR (board picks them up via U-Boot tftpboot).
# hw-test:   open BOARD_TTY, capture serial, write vm.status  (hardware equivalent of make test).
# hw:        build → hw-deploy → hw-test → report  (hardware equivalent of make all).
# hw-full:   build → test → hw-deploy → hw-test → report  (QEMU + hardware combined pipeline).
# A failed build, initramfs or deploy skips the board test: the board would boot whatever an
# earlier run left in TFTP_DIR. The report is always written. In hw-full only the board's own
# build counts. The old status files are removed first: `make build` can stop in preflight, and
# the old results would then pass for new ones.
# Both build the test programs, as `make all` does: `make ci-test` leaves only the x86_64 ones,
# and the tests that need them would be skipped on the board.
#
# Requires: BOARD_TTY set to a real USB-UART device (default /dev/ttyUSB0).
# board_reset() in lib/board.sh power-cycles through HW_SHELLY if set, else pulses HW_RELAY; falls back to a manual-reset
# warning when relay == BOARD_TTY (same device) or when HW_RELAY is absent.
hw-deploy:
	@bd="$(BUILD_DIR)/$(BOARD_CONFIG)-$(BOARD_ARCH)"; \
	if ! grep -qx 'STATUS=PASS' "$$bd/build.status" 2>/dev/null; then \
	    bash lib/mklog.sh "[hw-deploy] ERROR: no successful build in $$bd — nothing deployed, the board would boot an old kernel"; \
	    exit 1; \
	fi; \
	mkdir -p $(TFTP_DIR) 2>/dev/null || true; \
	img=$$(find "$$bd/arch" -name "Image" -o -name "bzImage" 2>/dev/null | head -1); \
	if [[ -n "$$img" ]]; then \
	    cp "$$img" "$(TFTP_DIR)/"; \
	    bash lib/mklog.sh "[hw-deploy] kernel   → $(TFTP_DIR)/$$(basename $$img)"; \
	else \
	    bash lib/mklog.sh "[hw-deploy] ERROR: kernel not found in $$bd/arch — run: make build CONFIGS=$(BOARD_CONFIG) ARCHS=$(BOARD_ARCH) first"; \
	    exit 1; \
	fi; \
	if cp "$(BUILD_DIR)/initramfs-$(BOARD_CONFIG)-$(BOARD_ARCH).cpio.gz" "$(TFTP_DIR)/initramfs-$(BOARD_ARCH).cpio.gz" 2>/dev/null; then \
	    bash lib/mklog.sh "[hw-deploy] initramfs → $(TFTP_DIR)/initramfs-$(BOARD_ARCH).cpio.gz"; \
	else \
	    bash lib/mklog.sh "[hw-deploy] ERROR: initramfs not found — run: make initramfs CONFIGS=$(BOARD_CONFIG) ARCHS=$(BOARD_ARCH) first"; \
	    exit 1; \
	fi; \
	dtb_file=$$(find "$$bd/arch" -name "$(BOARD_DTB).dtb" 2>/dev/null | head -1); \
	if [[ -z "$$dtb_file" ]]; then \
	    bash lib/mklog.sh "[hw-deploy] building DTBs ($(BOARD_DTB).dtb) ..."; \
	    lib/build-dtb.sh "$(BOARD_CONFIG)" "$(BOARD_ARCH)" || true; \
	    dtb_file=$$(find "$$bd/arch" -name "$(BOARD_DTB).dtb" 2>/dev/null | head -1); \
	fi; \
	if [[ -n "$$dtb_file" ]]; then \
	    cp "$$dtb_file" "$(TFTP_DIR)/vf2.dtb"; \
	    bash lib/mklog.sh "[hw-deploy] dtb      → $(TFTP_DIR)/vf2.dtb"; \
	else \
	    bash lib/mklog.sh "[hw-deploy] WARN: DTB $(BOARD_DTB).dtb not found — set BOARD_DTB or copy DTB manually to $(TFTP_DIR)/vf2.dtb"; \
	fi

hw-test:
	$(Q)TIMEOUT=$(HW_TIMEOUT) BUILD_DIR=$(BUILD_DIR) BOARD_TTY=$(BOARD_TTY) \
	    bash lib/board.sh $(BOARD_CONFIG) $(BOARD_ARCH)

# Power off and on through the Shelly, without a test: check the setup or recover a hung board.
hw-power-cycle:
	$(Q)bash lib/shelly.sh

hw:
	+@rc=0; \
	 rm -f "$(BUILD_DIR)/$(BOARD_CONFIG)-$(BOARD_ARCH)/"{build,vm}.status; \
	 { $(MAKE) NO_FETCH=1 build CONFIGS=$(BOARD_CONFIG) ARCHS=$(BOARD_ARCH) \
	   && { $(MAKE) programs || true; } \
	   && $(MAKE) initramfs CONFIGS=$(BOARD_CONFIG) ARCHS=$(BOARD_ARCH) \
	   && $(MAKE) hw-deploy \
	   && $(MAKE) hw-test; } || rc=1; \
	 $(MAKE) report CONFIGS=$(BOARD_CONFIG) ARCHS=$(BOARD_ARCH); \
	 exit $$rc

hw-full:
	+@$(MAKE) fetch
	+@rc=0; \
	 rm -f "$(BUILD_DIR)/$(BOARD_CONFIG)-$(BOARD_ARCH)/"{build,vm}.status; \
	 $(MAKE) build     CONFIGS="$(sort $(CONFIGS) $(BOARD_CONFIG))" ARCHS="$(sort $(ARCHS) $(BOARD_ARCH))" || rc=1; \
	 $(MAKE) programs                                                                                         || true; \
	 $(MAKE) initramfs CONFIGS="$(sort $(CONFIGS) $(BOARD_CONFIG))" ARCHS="$(sort $(ARCHS) $(BOARD_ARCH))"  || true; \
	 $(MAKE) test                                                                                             || rc=1; \
	 { $(MAKE) hw-deploy && $(MAKE) hw-test; }                                                                || rc=1; \
	 $(MAKE) report    CONFIGS="$(sort $(CONFIGS) $(BOARD_CONFIG))" ARCHS="$(sort $(ARCHS) $(BOARD_ARCH))"; \
	 exit $$rc

# ── Default: full pipeline ────────────────────────────────────────────────────
# Sub-make calls guarantee sequential execution even under make -j.
# The exported RUN_STAMP is inherited, so all stages share one timestamp.
# report always runs — even on build or test failure — so there is always an
# artifact to inspect.  The overall exit code reflects build+test failures.
all:
	+@$(MAKE) fetch
	+@rc=0; \
	 $(MAKE) build    || rc=1; \
	 $(MAKE) programs || true; \
	 $(MAKE) initramfs || true; \
	 $(MAKE) test     || rc=1; \
	 $(MAKE) report; \
	 exit $$rc

# ── Pipeline stages ───────────────────────────────────────────────────────────

# Auto-dispatch based on preset variables:
#   LINUX_NEXT=1         → error: use make fetch-next  (lib/fetch-next.sh)
#   STABLE_RC_BRANCH set → stable-rc branch fetch      (lib/fetch-stable-rc.sh)
#   STABLE_RELEASE set   → stable tag fetch             (lib/fetch.sh)
#   neither set          → mainline rc tag fetch        (lib/fetch.sh)
# Presets set these automatically based on the clone directory name.
# lib/fetch.sh falls back to local tags when ls-remote fails (e.g. transient TLS error).
fetch:
ifeq ($(NO_FETCH),1)
	@lib/mklog.sh "[fetch] Skipping (NO_FETCH=1) — using existing local state"
else ifeq ($(LINUX_NEXT),1)
	$(error [fetch] linux-next does not use rc tags — use: make fetch-next)
else ifneq ($(STABLE_RC_BRANCH),)
	@lib/mklog.sh "[fetch] stable-rc: fetching branch $(STABLE_RC_BRANCH) from $(KERNEL_TREE)"
	$(Q)lib/fetch-stable-rc.sh
else ifneq ($(STABLE_RELEASE),)
	@lib/mklog.sh "[fetch] stable: fetching latest $(STABLE_RELEASE).y tag from $(KERNEL_TREE)"
	$(Q)lib/fetch.sh
else
	@lib/mklog.sh "[fetch] mainline: fetching latest -rc tag from $(KERNEL_TREE)"
	$(Q)lib/fetch.sh
endif

# Explicit override targets — useful when running outside the preset-managed clones.
fetch-stable:
ifeq ($(NO_FETCH),1)
	@lib/mklog.sh "[fetch-stable] Skipping (NO_FETCH=1) — using existing local tag"
else
	$(if $(STABLE_RELEASE),,$(error STABLE_RELEASE is required — usage: make fetch-stable STABLE_RELEASE=7.1))
	@lib/mklog.sh "[fetch-stable] Fetching latest $(STABLE_RELEASE).y tag from $(KERNEL_TREE)"
	$(Q)lib/fetch.sh
endif

fetch-stable-rc:
ifeq ($(NO_FETCH),1)
	@lib/mklog.sh "[fetch-stable-rc] Skipping (NO_FETCH=1) — using existing local state"
else
	$(if $(STABLE_RC_BRANCH),,$(error STABLE_RC_BRANCH is required — set it in presets/ or pass STABLE_RC_BRANCH=linux-7.1.y))
	@lib/mklog.sh "[fetch-stable-rc] Fetching branch $(STABLE_RC_BRANCH) from $(KERNEL_TREE)"
	$(Q)lib/fetch-stable-rc.sh
endif

fetch-next:
ifeq ($(NO_FETCH),1)
	@lib/mklog.sh "[fetch-next] Skipping (NO_FETCH=1) — using existing local state"
else
	$(if $(filter 1,$(LINUX_NEXT)),,$(error LINUX_NEXT=1 is required — set it in presets/kernel-test-next.mk or pass LINUX_NEXT=1))
	@lib/mklog.sh "[fetch-next] Fetching origin/master from linux-next tree $(KERNEL_TREE)"
	$(Q)lib/fetch-next.sh
endif

# Build all CONFIGS × ARCHS; collect failures and exit non-zero if any failed.
# allmodconfig is included here (build only, not booted).
preflight:
	$(Q)lib/preflight.sh

build:
	$(Q)lib/preflight.sh
	$(Q)mkdir -p $(BUILD_DIR) && CCACHE_DIR=$(CCACHE_DIR) ccache -s > $(BUILD_DIR)/.ccache-stats-before 2>/dev/null || true
	$(Q)rm -f $(BUILD_DIR)/.monitor-samples
	$(Q)printf 'BUILD_TOTAL=%d\nTEST_TOTAL=%d\nCONFIGS=%s\nARCHS=%s\nBOOT_CONFIGS=%s\n' \
		$(_BUILD_TOTAL) $(_TEST_TOTAL) '$(CONFIGS)' '$(ARCHS)' '$(BOOT_CONFIGS)' > $(BUILD_DIR)/.run-plan
ifeq ($(NO_BUILD),1)
	@lib/mklog.sh "[build] Skipping (NO_BUILD=1) — using existing build artifacts"
else
	@lib/mklog.sh "[build] Kernel: $(KERNEL_VERSION) | Configs: $(CONFIGS) | Archs: $(ARCHS) | Parallel: $(PARALLEL_BUILDS)"
	$(Q)rc=0; \
	_pids=(); \
	_enqueue() { \
	    lib/build.sh "$$1" "$$2" & _pids+=("$$!"); \
	    while [[ $${#_pids[@]} -ge $(PARALLEL_BUILDS) ]]; do \
	        wait -n || rc=1; \
	        _new=(); for _p in "$${_pids[@]}"; do kill -0 "$$_p" 2>/dev/null && _new+=("$$_p") || true; done; \
	        _pids=("$${_new[@]}"); \
	    done; \
	}; \
	_flush() { local _p; for _p in "$${_pids[@]}"; do wait "$$_p" || rc=1; done; _pids=(); }; \
	for config in $(CONFIGS); do \
	    case "$$config" in defconfig|tinyconfig|allnoconfig|allmodconfig|randconfig) ;; *) continue ;; esac; \
	    for arch in $(ARCHS); do _enqueue "$$config" "$$arch"; done; \
	done; \
	_flush; \
	for config in $(CONFIGS); do \
	    case "$$config" in defconfig|tinyconfig|allnoconfig|allmodconfig|randconfig) continue ;; esac; \
	    for arch in $(ARCHS); do _enqueue "$$config" "$$arch"; done; \
	done; \
	_flush; \
	exit $$rc
endif

# Rebuild C test binaries (tests/programs/ and tests/ns/) without a full bootstrap.
# Runs automatically in 'make all' before initramfs, even when NO_BUILD=1.
# Run directly after changing C helper source to avoid a stale binary in the initramfs.
programs:
	@lib/mklog.sh "[programs] Building tests/programs/ and tests/ns/ binaries"
	$(Q)rc=0; \
	$(MAKE) --no-print-directory --silent -C tests/programs || rc=1; \
	$(MAKE) --no-print-directory --silent -C tests/ns       || rc=1; \
	exit $$rc

# Build tools/perf from KERNEL_TREE. Part of make extended.
# Hard deps (all installed by make bootstrap): libelf-dev libdw-dev pkg-config python3-dev libtraceevent-dev.
# Skip with NO_PERF_BUILD=1 on hosts where bootstrap has not been run.
perf-build:
ifeq ($(NO_PERF_BUILD),1)
	@lib/mklog.sh "[perf-build] skipped (NO_PERF_BUILD=1)"
	$(Q)mkdir -p $(BUILD_DIR)/perf && printf 'STATUS=SKIP\n' > $(BUILD_DIR)/perf/build.status
else
	@lib/mklog.sh "[perf-build] Building tools/perf from $(KERNEL_TREE)"
	$(Q)mkdir -p $(BUILD_DIR)/perf
	$(Q)for _t in pkg-config python3; do \
	    command -v "$$_t" >/dev/null 2>&1 || { \
	        lib/mklog.sh "[perf-build] ERROR: $$_t not found — run: make bootstrap" >&2; \
	        printf 'STATUS=FAIL\n' > $(BUILD_DIR)/perf/build.status; exit 1; }; done
	$(Q)for _lib in libelf libdw libtraceevent; do \
	    pkg-config --exists "$$_lib" 2>/dev/null || { \
	        lib/mklog.sh "[perf-build] ERROR: pkg-config $$_lib not found — run: make bootstrap" >&2; \
	        printf 'STATUS=FAIL\n' > $(BUILD_DIR)/perf/build.status; exit 1; }; done
	$(Q)if $(MAKE) -j$$(nproc) -C $(KERNEL_TREE)/tools/perf O=$(CURDIR)/$(BUILD_DIR)/perf \
	        >$(BUILD_DIR)/perf/build.log 2>&1; then \
	    lib/mklog.sh "[perf-build] PASS"; \
	    printf 'STATUS=PASS\n' > $(BUILD_DIR)/perf/build.status; \
	else \
	    grep ': error:' $(BUILD_DIR)/perf/build.log | head -10 >&2; \
	    lib/mklog.sh "[perf-build] FAIL — see $(BUILD_DIR)/perf/build.log"; \
	    printf 'STATUS=FAIL\n' > $(BUILD_DIR)/perf/build.status; \
	    exit 1; \
	fi
endif

# Build one initramfs per (config, arch) pair so each can include config-specific markers.
initramfs:
	@lib/mklog.sh "[initramfs] Configs: $(BOOT_CONFIGS) | Archs: $(ARCHS) | Parallel: $(PARALLEL_BUILDS)"
	$(Q)rc=0; \
	_pids=(); \
	for config in $(BOOT_CONFIGS); do \
	    for arch in $(ARCHS); do \
	        lib/initramfs.sh "$$config" "$$arch" & _pids+=("$$!"); \
	        while [[ $${#_pids[@]} -ge $(PARALLEL_BUILDS) ]]; do \
	            wait -n || rc=1; \
	            _new=(); for _p in "$${_pids[@]}"; do kill -0 "$$_p" 2>/dev/null && _new+=("$$_p") || true; done; \
	            _pids=("$${_new[@]}"); \
	        done; \
	    done; \
	done; \
	for _p in "$${_pids[@]}"; do wait "$$_p" || rc=1; done; \
	exit $$rc

# Boot BOOT_CONFIGS × ARCHS in QEMU/KVM and run tests.
# BUILD_ONLY_CONFIGS are excluded (allmodconfig, randconfig).
# File prerequisites trigger auto-build of missing/stale artifacts.
test: $(foreach c,$(BOOT_CONFIGS),$(foreach a,$(ARCHS),build/$(c)-$(a)/build.status)) \
     $(foreach c,$(BOOT_CONFIGS),$(foreach a,$(ARCHS),build/initramfs-$(c)-$(a).cpio.gz))
	@lib/mklog.sh "[test] Kernel: $(KERNEL_VERSION) | Configs: $(BOOT_CONFIGS) | Archs: $(ARCHS) | Parallel VMs: $(PARALLEL_VMS)"
	$(Q)rc=0; \
	_pids=(); \
	_flush() { local _p; for _p in "$${_pids[@]}"; do wait "$$_p" || rc=1; done; _pids=(); }; \
	for config in $(BOOT_CONFIGS); do \
	    for arch in $(ARCHS); do \
	        bstatus=$$(grep '^STATUS=' "build/$$config-$$arch/build.status" 2>/dev/null | cut -d= -f2); \
	        if [[ $$bstatus != PASS ]]; then \
	            lib/mklog.sh "[test] $$config $$arch  SKIP (build $${bstatus:-missing})"; \
	            rc=1; \
	            continue; \
	        fi; \
	        lib/vm.sh "$$config" "$$arch" & _pids+=("$$!"); \
	        while [[ $${#_pids[@]} -ge $(PARALLEL_VMS) ]]; do \
	            wait -n || rc=1; \
	            _new=(); for _p in "$${_pids[@]}"; do kill -0 "$$_p" 2>/dev/null && _new+=("$$_p") || true; done; \
	            _pids=("$${_new[@]}"); \
	        done; \
	    done; \
	done; \
	_flush; \
	exit $$rc

report:
	@lib/mklog.sh "[report] Writing to $(REPORT_DIR)/"
	$(Q)lib/report.sh

# Compare two report directories for behavioral changes (regressions / fixes).
# Usage: make diff [OLD=reports/...dir...] [NEW=reports/...dir...]
# Without arguments, compares the two most recent runs automatically.
OLD ?=
NEW ?=
# Live KPI dashboard — run in a separate terminal while make all is active.
# Shows: active builds/tests, cc1 count, kbuild-make depth, CPU%, load.
# Also writes per-sample data to build/.monitor-samples for peak aggregation in metrics.txt.
monitor:
	@lib/monitor.sh

diff:
	$(Q)if [[ -z "$(OLD)" && -z "$(NEW)" ]]; then \
	    lib/diff.sh; \
	elif [[ -n "$(OLD)" && -n "$(NEW)" ]]; then \
	    lib/diff.sh "$(OLD)" "$(NEW)"; \
	else \
	    echo "ERROR: diff requires both OLD= and NEW=, or neither" >&2; exit 1; \
	fi

# Pin this clone's newest run as the regression baseline for its label (KT-007):
# reports/baseline-<label> (BASELINE_SERIES=1: baseline-<label>-<series>).
# Later runs of the same label also diff against it. RUN=<report dir> pins that run.
baseline:
	$(Q)BASELINE_SERIES="$(BASELINE_SERIES)" lib/baseline.sh baseline $(RUN)

# Analyse compiler warnings from existing build logs (re-runs without rebuilding).
# Writes warnings-summary.txt + per-combo warnings-<config>-<arch>.txt to the
# latest report dir. Also runs automatically at the end of every 'make all'.
warnings:
	$(Q)lib/warnings.sh

# Pin this clone's newest run as the warning baseline for its label (KT-007):
# reports/warnings-baseline-<label>; same RUN= / BASELINE_SERIES= as 'baseline'.
warnings-baseline:
	$(Q)BASELINE_SERIES="$(BASELINE_SERIES)" lib/baseline.sh warnings-baseline $(RUN)

# Capture dmesg from the running host kernel, run analysis, and diff vs previous.
# Usage: make dmesg [DMESG_LABEL=mainline|stable|longterm|linux-next]
dmesg:
	$(Q)lib/dmesg.sh "$(DMESG_LABEL)"

# Run all C programs under Valgrind (local only; builds glibc/static variants).
# Logs written to valgrind/ (gitignored). ENOSYS exits counted as skip.
valgrind:
	$(Q)scripts/valgrind.sh

# Install built kernel(s) to /boot and update mkinitcpio + GRUB.
# Designed for daily-driver use with CONFIGS=localconfig ARCHS=x86_64.
# Runs olddefconfig (handles version-change config drift), builds modules
# (fast — reuses ccache), runs dkms autoinstall for out-of-tree modules
# (nvidia, vbox, …), then needs sudo for /boot writes.
install:
	@bash lib/mklog.sh "[install] Config: $(CONFIGS) | Arch: $(ARCHS)"
	$(Q)for config in $(CONFIGS); do \
		for arch in $(ARCHS); do \
			bash lib/mklog.sh "[install] $$config $$arch"; \
			lib/install.sh "$$config" "$$arch"; \
		done; \
	done

install-fast:
	@bash lib/mklog.sh "[install-fast] Config: $(CONFIGS) | Arch: $(ARCHS)"
	$(Q)for config in $(CONFIGS); do \
		for arch in $(ARCHS); do \
			bash lib/mklog.sh "[install-fast] $$config $$arch"; \
			lib/install-fast.sh "$$config" "$$arch"; \
		done; \
	done

# Remove installed kernel-test kernels completely (KT-005): vmlinuz, initramfs,
# System.map, preset, conf, /lib/modules/<kver>, DKMS state. No target = prune:
# debris + every bootable kt kernel beyond the newest KEEP (running counted) +
# unowned leftover module dirs. Plan first, then [y/N]; DRY_RUN=1 previews.
uninstall:
	$(Q)KEEP="$(KEEP)" YES="$(YES)" DRY_RUN="$(DRY_RUN)" \
	    BOOT_SUFFIX="$(BOOT_SUFFIX)" KVER="$(KVER)" lib/uninstall.sh

# Read-only overview of every kernel on the system and the uninstall plan.
list-kernels:
	$(Q)KEEP="$(KEEP)" lib/list-kernels.sh

# ── Config archive ────────────────────────────────────────────────────────────

# Scan all report directories and populate configs/archive_passed/ and
# configs/archive_failed/ with deduplicated config files.
# Deduplicates by SHA256; a config that ever produced PASS goes to archive_passed/
# even if it also failed in other runs.
config-archive:
	$(Q)scripts/config-archive.sh

# Merge all per-source failure indexes into consolidation/index.{txt,html}.
# Sources: consolidation/<source>/archive_failed/index.txt (populated manually).
# consolidation/ is gitignored — output stays local.
consolidate-index:
	$(Q)scripts/consolidate-index.sh

# ── Kconfig static analysis ───────────────────────────────────────────────────

# Scan a kernel subsystem for missing 'select' dependencies.
# Usage: make kconfig-check SUBSYSTEM=pinctrl [VERIFY=1] [ARCHS=arm64] [DRIVER=pinctrl-bm1880] [PASS2=1] [SKIP_CFGS=CONFIG_DEBUG_FS,CONFIG_PM] [GATE_CFGS=CONFIG_GPIOLIB]
kconfig-check:
	@test -n "$(SUBSYSTEM)" || { echo "ERROR: SUBSYSTEM= is required — usage: make kconfig-check SUBSYSTEM=<name>"; exit 1; }
	$(Q)ARCH=$(firstword $(ARCHS)) scripts/kconfig-check.sh "$(SUBSYSTEM)"

# Exhaustive per-option build+boot sweep for a kernel subsystem.
# Enumerates all config entries in drivers/<SUBSYSTEM>/Kconfig and builds+boots each.
# Usage: make kconfig-build SUBSYSTEM=pinctrl [ARCHS=arm64] [DRY_RUN=1] [GATE_CFGS=CONFIG_X]
kconfig-build:
	@test -n "$(SUBSYSTEM)" || { echo "ERROR: SUBSYSTEM= is required — usage: make kconfig-build SUBSYSTEM=<name>"; exit 1; }
	$(Q)scripts/build-kconfig.sh

# ── Replay archived config ────────────────────────────────────────────────────

# Replay an archived config file through the full pipeline.
# Parses config + arch from the archive filename, warns on kernel version mismatch,
# then delegates to 'make all NO_FETCH=1' with SEED_CONFIG set.
# Usage: make replay CONFIG_FILE=configs/archive_passed/kconfig-tinyconfig-x86_64-v7.2-rc2-<sha256>.config
replay:
	@if [[ -z "$(CONFIG_FILE)" ]]; then \
	    echo "ERROR: CONFIG_FILE= is required."; \
	    echo "  make replay CONFIG_FILE=configs/archive_passed/kconfig-<config>-<arch>-<version>-<sha256>.config"; \
	    exit 1; \
	fi; \
	base=$$(basename "$(CONFIG_FILE)" .config); \
	rest=$${base#kconfig-}; \
	config=""; arch=""; \
	for arch_try in $(ARCHS_ALL); do \
	    if [[ "$$rest" == *"-$$arch_try-"* ]]; then \
	        config=$${rest%%-$$arch_try-*}; \
	        arch=$$arch_try; \
	        break; \
	    fi; \
	done; \
	if [[ -z "$$config" || -z "$$arch" ]]; then \
	    echo "ERROR: Cannot parse config/arch from filename: $$base"; \
	    exit 1; \
	fi; \
	after=$${rest#$$config-$$arch-}; \
	sha=$$(grep -oE '[0-9a-f]{64}' <<< "$$after" | head -1); \
	version=$${after%%-$$sha*}; \
	if [[ -n "$$version" && "$$version" != "$(KERNEL_VERSION)" ]]; then \
	    echo "WARN: archived config is from $$version; current kernel is $(KERNEL_VERSION)"; \
	fi; \
	seed=$$(realpath "$(CONFIG_FILE)"); \
	echo "[replay] config=$$config arch=$$arch version=$$version seed=$$seed"; \
	$(MAKE) all NO_FETCH=1 CONFIGS="$$config" ARCHS="$$arch" SEED_CONFIG="$$seed"

# Binary-search a failing archived config to isolate the responsible option(s).
# Produces a minimal reproducer config and a draft FINDINGS.md entry.
# Usage: make bisect CONFIG_FILE=configs/archive_failed/kconfig-<config>-<arch>-...-BOOT_FAIL-*.config
#        make bisect CONFIG_FILE=<path> DRY_RUN=1     # preview plan without building
bisect:
	@if [[ -z "$(CONFIG_FILE)" ]]; then \
	    echo "ERROR: CONFIG_FILE= is required."; \
	    echo "  make bisect CONFIG_FILE=configs/archive_failed/kconfig-<config>-<arch>-<version>-<sha256>-<FAILURE>.config"; \
	    exit 1; \
	fi
	$(Q)CONFIG_FILE="$(CONFIG_FILE)" DRY_RUN="$(DRY_RUN)" PINNED_OPTS="$(PINNED_OPTS)" \
	    scripts/config-bisect.sh

# ── Boot canary ───────────────────────────────────────────────────────────────

# Patch KERNEL_TREE/drivers/misc/ with built-in diagnostic modules.
# Copies modules/boot_canary/ and modules/debug_42/ sources, then adds
# Kconfig entries and obj- lines to the kernel tree (idempotent).
# Must be run once before 'make all CANARY=1'.
# Usage: make canary-patch [KERNEL_TREE=~/git/linux]
canary-patch:
	$(Q)scripts/canary-patch.sh

# ── Patch verification ────────────────────────────────────────────────────────

# Build FILES with GCC and/or Clang across VERIFY_ARCHS.
# Optionally compare before/after a base git commit (BASE=<ref>).
# Usage: make verify-patch FILES=security/landlock/fs.o [BASE=v7.2-rc4] [COMPILER=gcc|clang|both] [ARCHS="arm64 x86_64"] [CLEAN=1]
verify-patch:
	@test -n "$(FILES)" || { echo "ERROR: FILES= is required — e.g. FILES=security/landlock/fs.o"; exit 1; }
	$(Q)ARCHS="$(VERIFY_ARCHS)" CONFIG="$(CONFIG)" scripts/verify-patch.sh

# Check own patches on the newest stable-rc and count the good rcs (KT-019). Informs only.
# A patch takes part when PATCH_DIR/<topic>/ has rc-check.conf and rc-repro.sh.
# Usage: make patch-rc [TOPIC=vdso-memcpy-os] [SERIES=7.3] [FORCE=1]
PATCH_TREE ?= $(HOME)/git/linux-dev
PATCH_DIR  ?= $(PATCH_TREE)/.work
patch-rc patch-rc-status: export PATCH_TREE := $(PATCH_TREE)
patch-rc patch-rc-status: export PATCH_DIR  := $(PATCH_DIR)
patch-rc patch-rc-status: export TOPIC      := $(TOPIC)
patch-rc patch-rc-status: export SERIES     := $(SERIES)
patch-rc patch-rc-status: export FORCE      := $(FORCE)
patch-rc:
	+$(Q)$(MAKE) programs || true
	$(Q)scripts/patch-rc.sh check
patch-rc-status:
	$(Q)scripts/patch-rc.sh status

# ── Cleanup ───────────────────────────────────────────────────────────────────

clean:
	@echo "[clean] Removing $(BUILD_DIR)/ $(CACHE_DIR)/"
	$(Q)rm -rf $(BUILD_DIR) $(CACHE_DIR)

# tidyup: cron-safe reclaim — delete regenerable build/scratch older than
# TIDY_AGE_DAYS (default 14), ALWAYS preserving the pinned BusyBox binaries in
# cache/.  The shared ccache is bounded by its own cap, never age-swept here.
# DRY_RUN=1 lists what would go without deleting.
tidyup:
	$(Q)TIDY_AGE_DAYS=$(TIDY_AGE_DAYS) DRY_RUN=$(DRY_RUN) \
	    BUILD_DIR=$(BUILD_DIR) CACHE_DIR=$(CACHE_DIR) \
	    CCACHE_SHARED=$(CCACHE_SHARED) lib/tidyup.sh

distclean: clean
	@echo "[distclean] Removing build/ and cache/ only."
	@echo "[distclean] Reports and archives live in DATA_REPO ($(DATA_REPO)) — manage separately."

# ── Help ──────────────────────────────────────────────────────────────────────

define HELP_TEXT
kernel-test — Linux -rc kernel test harness

Targets:
  bootstrap        Install all build and test dependencies (distro-aware, needs sudo); installs musl-tools; builds C test binaries (tests/ns/ ns-uts…ns-time, tests/programs/ perf-event arena-test syscall-tests serial-capture); downloads BusyBox; activates git hooks
  busybox          Download the pinned BusyBox test userland for ARCHS into cache/ (checksum-verified; also done on demand by initramfs)
  hw-bootstrap     Install hardware board test infrastructure (needs sudo): dnsmasq DHCP+TFTP on HW_IFACE, systemd-networkd static IP, USB relay udev rule, creates TFTP_DIR; DRY_RUN=1 to preview
  hooks            Activate git hooks only (no package install)
  all              Full pipeline: fetch → build → initramfs → test → report  [default]
  fetch            Fetch: auto-dispatches by preset — mainline -rc tag / stable vX.Y.* tag / stable-rc branch tip / errors on linux-next (use fetch-next)
  fetch-stable     Explicit stable tag fetch  (requires STABLE_RELEASE=; useful outside preset-managed clones)
  fetch-stable-rc  Explicit stable-rc branch fetch  (requires STABLE_RC_BRANCH=; useful outside preset-managed clones)
  fetch-next       linux-next branch fetch  (requires LINUX_NEXT=1; set automatically by presets/kernel-test-next.mk)
  smoke            Quick sanity: kunitconfig + tinyconfig, no fetch (preset auto-selected by directory name)
  full             Broader coverage: bootable configs (kunitconfig tinyconfig defconfig randdefconfig rand500config), no fetch
  ns-smoke         Namespace smoke: kunitnsconfig + tinynsconfig (mirrors smoke; requires make bootstrap)
  ns-full          Namespace full: kunitnsconfig tinynsconfig defnsconfig randdefnsconfig rand500nsconfig (mirrors full)
  extended         Full verification: perf-build first, then full + ns-full (10 configs); all phases run even on partial failure; perf status visible in both reports; exit non-zero if any phase failed
  focus            Tests for the areas the kernel lists work on now: focusconfig (KASAN, lock checker, 2 CPUs), x86_64 unless ARCHS= is given; ends with short feedback
  focus-weekly     For a weekly run: fetch the newest kernel, focus tests, list ranking, feedback (new / still failing / fixed since the last run)
  focus-feedback   Print the feedback of the newest focus run again
  lkml-scan        Rank kernel areas by patches on the subscribed lists, mark areas without a test; read-only (LKML_MAILDIRS= in local.mk, DAYS=14)
  laptop-check     Test the laptop's devices (tests/hw/laptop.txt) on the running kernel, compare with the last check, store in DATA_REPO/laptop/; no root; NO_STORE=1 only shows
  local            Daily-driver build: localconfig x86_64 only, no fetch, no build timeout
  vf2              VisionFive 2 (JH7110) QEMU validation: vf2config riscv only, no fetch
  hw-deploy        Copy kernel + initramfs to TFTP_DIR (default: ./tftp/); board fetches via U-Boot tftpboot; BOARD_CONFIG/BOARD_ARCH selectable
  hw-test          Open BOARD_TTY, capture serial, write vm.status — hardware equivalent of make test; requires BOARD_TTY
  hw-power-cycle   Switch the board off and on through the Shelly at HW_SHELLY, without a test
  hw               Hardware pipeline: build → hw-deploy → hw-test → report — hardware equivalent of make all
  hw-full          Combined pipeline: build → test (QEMU) → hw-deploy → hw-test → report
  checkout         Fetch and checkout a specific tag or commit  (requires TAG=)
  info             Show current tag/commit checked out in KERNEL_TREE
  build            Build kernels for all CONFIGS × ARCHS
  programs         Rebuild C test binaries (tests/programs/ and tests/ns/) without system packages; runs automatically before initramfs in 'make all'
  perf-build       Build tools/perf from KERNEL_TREE; writes build/perf/build.status (PASS/FAIL/SKIP); result appears in summary.txt; NO_PERF_BUILD=1 to skip
  initramfs        Assemble BusyBox cpio initramfs for each arch; injects tests/custom/*.sh, tests/ns/bin/<arch>/ns-*, tests/programs/*/bin/<arch>/*
  test             Boot each (config, arch) in QEMU/KVM and run tests
  report           Generate HTML/text report; exits 1 when OVERALL=FAIL (any build/boot/test/mismatch failure)
  diff             Compare two report dirs for regressions/fixes; auto-detects latest two if OLD=/NEW= omitted
  baseline         Pin this clone's newest run as its label's baseline (reports/baseline-<label>); RUN=<dir> BASELINE_SERIES=1
  warnings         Analyse compiler warnings from build logs; writes warnings-summary.txt + per-combo files to latest report dir; also runs automatically after every 'make all'
  warnings-baseline  Same as baseline, for warnings (reports/warnings-baseline-<label>)
  install          Install built kernel to /boot as vmlinuz-kt-<config>-<label>-<version>-<arch> (e.g. kt-localconfig-stable-rc-7.2.13-rc2-x86_64); writes /etc/grub.d/06_kernel-test for explicit GRUB menu entries; olddefconfig + modules + dkms + mkinitcpio + grub-mkconfig (needs sudo, x86_64 only)
  install-fast     Bisect shortcut: copy bzImage to the existing /boot/vmlinuz-kt-* file only; skips modules/mkinitcpio/grub-mkconfig; fails if the target file does not already exist (needs sudo, x86_64 only)
  uninstall        Remove installed kernel-test kernels completely (image, initramfs, preset, conf, modules, DKMS); no target = keep newest KEEP=5 (running counted) + remove debris and unowned leftover /lib/modules dirs; BOOT_SUFFIX=/KVER= for one kernel; plan + [y/N] (YES=1 skips); DRY_RUN=1 previews (needs sudo, x86_64 only)
  list-kernels     List every kernel on the system (distro, kernel-test, debris, leftover modules) with owner, state, size, running/GRUB-default markers and the uninstall plan; read-only
  dmesg            Capture host kernel dmesg, analyse errors/hardware, run snapshot, diff both vs previous (writes DATA_REPO/dmesg/)
  valgrind         Run all C programs under Valgrind (local only; glibc/static build; logs in valgrind/)
  init-data-repo   Initialise DATA_REPO from scratch (one-time; bootstrap handles clone+pull on existing machines)
  config-archive   Scan DATA_REPO/reports/ and populate DATA_REPO/configs/archive_*/; auto-commits to data repo
  consolidate-index  Merge DATA_REPO/consolidation/<source>/archive_failed/index.txt → DATA_REPO/consolidation/index.{txt,html}
  replay           Re-test an archived config on the current kernel  (requires CONFIG_FILE=)
  bisect           Binary-search a failing config to find the responsible option(s)  (requires CONFIG_FILE=; opt: DRY_RUN=1 PINNED_OPTS=CONFIG_X,CONFIG_Y)
  canary-patch     Patch KERNEL_TREE/drivers/misc/ with boot diagnostic modules; run once before 'make all CANARY=1'
  kconfig-check    Static analysis: find missing 'select' in a subsystem Kconfig  (requires SUBSYSTEM=; opt: DRIVER= ARCHS= VERIFY=1 PASS2=1 SKIP_CFGS=CONFIG_X GATE_CFGS=CONFIG_X)
  kconfig-build    Exhaustive build+boot sweep for all options in a subsystem Kconfig  (requires SUBSYSTEM=; opt: DRIVER= ARCHS= DRY_RUN=1 GATE_CFGS=)
  verify-patch         Build FILES with GCC+Clang across VERIFY_ARCHS; optional before/after via BASE=  (requires FILES=; opt: BASE= COMPILER=gcc|clang|both VERIFY_ARCHS= CLEAN=1)
  patch-rc             Check own patches on the newest stable-rc: bug without, no bug with the patch, VM tests (opt: TOPIC= SERIES= FORCE=1)
  patch-rc-status      Show per patch how many of the 3 good stable-rcs are there (read-only; opt: TOPIC=)
  verify-traceability  Check story CAP ids ↔ docs/CAPABILITIES.md ↔ test files are all consistent
  verify-changelog  Fleet-standard (SH-063) CHANGELOG freshness check: VERSION must be documented via a stamped heading or a non-empty Unreleased section; SKIP_CHANGELOG=1 bypasses
  lint                 Tier 1 CI checks: shellcheck (bash + POSIX sh), bash -n, memory sizes, test-inventory, design doc, PR title
  ci-test          Tier 2 CI checks: fixture-based harness self-tests (no kernel build, no QEMU)
  hook-commit      Fleet tier — ~15 s commit-stage gate (SH-042): shellcheck-staged
  hook-push        Fleet tier — ~2 min push-stage gate (SH-042): lint + ci-test
  ci               Run the full GitHub Actions pipeline locally: lint → programs → ci-test (i386 excluded)
  dev-test         ≤6-min branch verification gate: >70% of 41 decision paths; fixed core + random draw (SEED=N, BUDGET=N)
  hook-dev-test    Toggle dev-test in .githooks/pre-push (per-machine opt-in; run again to remove)
  bug-hunt         Claude Code bug hunt: find 3 high-severity bugs; results in bug-hunt/ (MAX_MINUTES=30 MAX_TURNS=80; requires claude CLI)
  tidyup           Cron-safe reclaim: delete regenerable build/scratch older than TIDY_AGE_DAYS (14); keeps BusyBox; DRY_RUN=1 previews
  clean            Remove build/ and cache/ (also deletes the BusyBox binaries — use tidyup for routine reclaim)
  distclean        Remove build/ and cache/ (reports/archives in DATA_REPO — manage separately)
  help             Show this message

Config profiles (CONFIGS=):
  defconfig        Boot+test  Architecture default — broad baseline coverage
  tinyconfig       Boot+test  Minimal kernel — tests lower bound of functionality
  allnoconfig      Boot+test  Everything disabled — absolute minimum boot path
  kunitconfig      Boot+test  defconfig + KUnit framework; KTAP results shown as kunit:N/N
  kunitrandconfig  Boot+test  defconfig + all available KUnit test modules (random set per run); requires rebuild each run; KUnit KTAP tracked
  rand500config    Boot+test  tinyconfig + 500 random =y options (constrained: no sanitizers, torture tests, non-gzip compressors)
  randdefconfig    Boot+test  defconfig with 300 randomly disabled options; heavy subsystems forced off; KERNEL_GZIP pinned
  localconfig      Boot+test  /proc/config.gz base (running kernel); daily-driver; not in default CONFIGS
  vf2config        Boot+test  StarFive JH7110 (VisionFive 2); riscv-only; defconfig base + JH7110 built-in drivers + LOCALVERSION=-vf2; not in default CONFIGS
  allmodconfig     Build only All options as modules — catches build-time regressions
  randconfig       Build only Fully random config — catches compile-time regressions; constrained to exclude non-gzip compressors (BUILD_TIMEOUT capped)
  randkconfigconfig-<OPT>  Boot+test  Generated per-option by kconfig-build sweep; not in default CONFIGS; one per subsystem config entry

Variables (current values):
  KERNEL_TREE         = $(KERNEL_TREE)
  STABLE_KERNEL_TREE  = $(STABLE_KERNEL_TREE)  (used when STABLE_RELEASE is set)
  STABLE_RELEASE      = $(if $(STABLE_RELEASE),$(STABLE_RELEASE),(not set — mainline rc mode))
  STABLE_RC_BRANCH    = $(if $(STABLE_RC_BRANCH),$(STABLE_RC_BRANCH),(not set — used by: make fetch-stable-rc))
  TAG                 = $(if $(TAG),$(TAG),(not set — used by: make checkout TAG=v7.2-rc2))
  ARCHS_ALL           = $(ARCHS_ALL)  (fixed set of all supported arches; used internally for filename parsing in config-archive/bisect/replay)
  ARCHS               = $(ARCHS)
  CONFIGS             = $(CONFIGS)
  TIMEOUT             = $(TIMEOUT)s    (VM boot timeout per config)
  BUILD_TIMEOUT       = $(BUILD_TIMEOUT)s  (per-kernel build timeout; 0 = no limit — use for localconfig; defconfig/kunitconfig x86_64 needs ~10–12 min)
  GCC                 = $(GCC)  (compiler binary; e.g. GCC=gcc-15 for stable kernels that predate GCC 16)
  DATA_REPO           = $(DATA_REPO)  (sibling data repository: reports/, configs/archive_*/, consolidation/)
  REPORT_DIR          = $(REPORT_DIR)  (= DATA_REPO/reports; set automatically)
  V                   = $(V)  (set to 1 for verbose output)
  NO_FETCH            = $(NO_FETCH)  (set to 1 to skip git fetch and use local tags)
  NO_BUILD            = $(NO_BUILD)  (set to 1 to skip kernel build and use existing build artifacts)
  LINUX_NEXT          = $(LINUX_NEXT)  (set to 1 by presets/kernel-test-next.mk; redirects fetch to make fetch-next)
  DMESG_LABEL         = $(DMESG_LABEL)  (label for make dmesg: mainline/stable/longterm/linux-next)
  SNAPSHOT            = $(SNAPSHOT)  (set to 0 to skip snapshot step in make dmesg)
  LABEL               = $(if $(LABEL),$(LABEL),(auto: STABLE_RELEASE→stable, linux-next tree→linux-next, vX.Y.Z→stable, else mainline))  (report dir prefix; set LABEL=longterm to override)
  CONFIG_FILE         = $(if $(CONFIG_FILE),$(CONFIG_FILE),(not set — used by: make replay/bisect CONFIG_FILE=<archive-path>))
  SEED_CONFIG         = $(if $(SEED_CONFIG),$(SEED_CONFIG),(not set — set automatically by make replay; seeds build.sh config step from archived .config))
  SUBSYSTEM           = $(if $(SUBSYSTEM),$(SUBSYSTEM),(not set — required by: make kconfig-check/kconfig-build SUBSYSTEM=<name>))
  DRIVER              = $(if $(DRIVER),$(DRIVER),(not set — restrict kconfig-check/kconfig-build to one driver: DRIVER=pinctrl-bm1880))
  VERIFY              = $(VERIFY)  (set to 1 to confirm kconfig-check candidates with an object build; arch from ARCHS)
  DRY_RUN             = $(DRY_RUN)  (set to 1 to print bisect candidate list + time estimate, or kconfig-build option list, without building)
  PINNED_OPTS         = $(if $(PINNED_OPTS),$(PINNED_OPTS),(not set — comma- or space-separated options injected into every bisect test step but not the baseline; used for multi-pass interaction bisect))
  PASS2               = $(PASS2)  (set to 1 to enable IS_ENABLED() pass in kconfig-check; high false-positive rate)
  SKIP_CFGS           = $(if $(SKIP_CFGS),$(SKIP_CFGS),(not set — skip symbols as candidates: SKIP_CFGS=CONFIG_DEBUG_FS,CONFIG_PM))
  GATE_CFGS           = $(if $(GATE_CFGS),$(GATE_CFGS),(not set — comma-separated extra symbols to enable for drivers inside nested if blocks))
  CANARY              = $(CANARY)  (set to 1 to inject CONFIG_BOOT_CANARY=y + CONFIG_DEBUG_42=y; requires prior 'make canary-patch')
  FILES               = $(if $(FILES),$(FILES),(not set — required by: make verify-patch FILES=security/landlock/fs.o))
  BASE                = $(if $(BASE),$(BASE),(not set — git ref for before/after in: make verify-patch BASE=v7.2-rc4))
  COMPILER            = $(COMPILER)  (gcc|clang|both — compiler selection for make verify-patch; default: both)
  VERIFY_ARCHS        = $(VERIFY_ARCHS)  (architectures for make verify-patch; defaults to ARCHS so ARCHS=x86_64 works as expected)
  TOPIC               = $(if $(TOPIC),$(TOPIC),(not set — make patch-rc checks every waiting patch))
  SERIES              = $(if $(SERIES),$(SERIES),(not set — make patch-rc uses the newest series with an rc))
  PATCH_DIR           = $(PATCH_DIR)  (patch notes: one folder per topic with rc-check.conf and rc-repro.sh)
  CLEAN               = $(CLEAN)  (set to 1 to force clean rebuild of each build dir in make verify-patch)
  BOARD_CONFIG        = $(BOARD_CONFIG)  (config profile for make hw / make hw-test / make hw-deploy; default: vf2config)
  BOARD_ARCH          = $(BOARD_ARCH)  (arch for make hw / make hw-test / make hw-deploy; default: riscv)
  BOARD_DTB           = $(BOARD_DTB)  (DTB filename without .dtb; built from kernel tree and served via TFTP; v1.3B: jh7110-starfive-visionfive-2-v1.3b)
  TFTP_DIR            = $(TFTP_DIR)  (local TFTP root for make hw-deploy; default: ./tftp/)
  HW_TIMEOUT          = $(HW_TIMEOUT)  (serial capture timeout for board boot in seconds; default: 120)
  HW_PRE_BOOT_TIMEOUT = $(HW_PRE_BOOT_TIMEOUT)  (seconds to wait for U-Boot banner before starting HW_TIMEOUT; default: 90)
  HW_IFACE            = $(HW_IFACE)  (Ethernet interface for isolated test network; default: eno1)
  HW_HOST_IP          = $(HW_HOST_IP)  (static IP assigned to HW_IFACE by hw-bootstrap; default: 192.168.100.1)
  HW_DHCP_RANGE       = $(HW_DHCP_RANGE)  (DHCP pool for board; default: 192.168.100.100,192.168.100.200)
  HW_RELAY            = $(HW_RELAY)  (USB relay device symlink for board_reset; default: /dev/vf2-relay)
  HW_RELAY_VID        = $(HW_RELAY_VID)  (USB vendor ID of relay; CH340 default: 1a86)
  HW_RELAY_PID        = $(HW_RELAY_PID)  (USB product ID of relay; CH340 default: 7523)
  HW_SHELLY           = $(if $(HW_SHELLY),$(HW_SHELLY),(not set — optional: address of a Shelly that power-cycles the board before each board test))
  HW_SHELLY_ID        = $(HW_SHELLY_ID)  (output number of the Shelly; default: 0)
  HW_SHELLY_OFF_SECS  = $(HW_SHELLY_OFF_SECS)  (seconds without power, 3-60; default: 5)
  HW_SHELLY_NETRC     = $(if $(HW_SHELLY_NETRC),$(HW_SHELLY_NETRC),(not set — netrc file with the login of the Shelly, if it has a password))
  PARALLEL_BUILDS     = $(PARALLEL_BUILDS)  (concurrent kernel builds; per-build -j = nproc/N floor 2; lower on <8-core hosts)
  PARALLEL_VMS        = $(PARALLEL_VMS)  (concurrent QEMU VMs; each VM uses 512M–1G RAM; 4 VMs ≈ 3G; lower to 2 on <8G RAM hosts)
  SEED                = $(if $(SEED),$(SEED),(not set — make dev-test SEED=N for reproducible random draw))
  BUDGET              = $(if $(BUDGET),$(BUDGET),(not set — make dev-test BUDGET=N overrides 300s time cap; default: 300))
  MAX_MINUTES         = $(if $(MAX_MINUTES),$(MAX_MINUTES),(not set — make bug-hunt MAX_MINUTES=N overrides 30 min time cap))
  MAX_TURNS           = $(if $(MAX_TURNS),$(MAX_TURNS),(not set — make bug-hunt MAX_TURNS=N overrides 80 agent turn cap))

Note: always use 'make all NO_FETCH=1 ...' rather than chaining 'build test report'
  individually — chaining stops at the first failure, so tests and the report
  are skipped when any build fails. 'make all' continues through all stages and
  always writes a report; the test loop automatically skips configs that did not build.

Note: run 'make clean' when switching between kernel trees (e.g. mainline → stable
  or stable → mainline). Build directories contain generated headers tied to the
  source tree they were built from; reusing them across trees causes subtle mismatches.

  'make fetch' auto-dispatches based on the preset loaded for this clone:
    mainline   (kernel-test)            → fetches latest v*-rc* tag
    stable     (kernel-test-stable)     → fetches latest vX.Y.* tag   (preset: STABLE_RELEASE=7.1)
    stable-rc  (kernel-test-stable-rc)  → fetches linux-X.Y.y branch  (preset: STABLE_RC_BRANCH=linux-7.1.y)
    linux-next (kernel-test-next)       → error; use make fetch-next   (preset: LINUX_NEXT=1; KERNEL_TREE=~/git/linux-next)

── Testing kernel releases ─────────────────────────────────────────────────────
  (identical workflow in all four clones — preset handles the differences)

  make fetch                                   # fetch the right thing for this clone
  make smoke                                   # quick sanity: kunitconfig + tinyconfig, all archs
  make full                                    # broader: 5 bootable configs, all archs
  make all NO_FETCH=1                          # full pipeline: all 9 configs + archs

── Daily-driver install ────────────────────────────────────────────────────────

  make local                                   # build localconfig x86_64 (no timeout)
  make install CONFIGS=localconfig ARCHS=x86_64  # install to /boot + mkinitcpio + GRUB (needs sudo)
  make list-kernels                            # every kernel + what uninstall would do (read-only)
  make uninstall [DRY_RUN=1] [KEEP=5]          # keep newest 5 kt kernels (running counted), drop debris

  # Stable: preset sets GCC=gcc-15 automatically (stable kernels predate GCC 16).
  # Stable-rc: version (e.g. v7.1.4-rc2) is read from kernel Makefile; no git tag needed.
  # Pin a specific stable release instead of fetching latest:
  make checkout TAG=v7.1.3 STABLE_RELEASE=7.1
  make all NO_FETCH=1

── More ────────────────────────────────────────────────────────────────────────

  make info                                    # show HEAD commit, tag, kernel Makefile version

  # Fast iteration on test scripts — skip rebuild, repack initramfs and re-run tests
  make all NO_FETCH=1 NO_BUILD=1 CONFIGS=tinyconfig

  # Single config + arch (quick check; report always written even on failure)
  make all NO_FETCH=1 CONFIGS=defconfig ARCHS=x86_64

  # Regression diff — auto-detects two most recent same-label runs
  make diff
  make diff OLD=reports/mainline-7.2-...-v7.2-rc1 NEW=reports/mainline-7.2-...-v7.2-rc2

  # Pin current results as baseline; future 'make all' runs auto-diff against it
  make baseline

  # Rename old-format report dirs to new label-prefixed format
  bash scripts/migrate-reports.sh          # dry-run — shows what would change
  bash scripts/migrate-reports.sh --apply  # rename dirs + update baseline symlink

  # Re-test an archived config on the current kernel
  make replay CONFIG_FILE=configs/archive_passed/kconfig-tinyconfig-x86_64-v7.2-rc2-<sha256>.config
  make replay CONFIG_FILE=configs/archive_failed/kconfig-randconfig-x86_64-v7.2-rc2-<sha256>-BUILD_FAIL.config

  # Bisect a failing archived config to find the responsible option(s)
  make bisect CONFIG_FILE=configs/archive_failed/kconfig-rand500config-i386-<version>-<sha256>-BOOT_FAIL-timeout.config DRY_RUN=1
  make bisect CONFIG_FILE=configs/archive_failed/kconfig-rand500config-i386-<version>-<sha256>-BOOT_FAIL-timeout.config
  # Multi-pass: pin first suspect, bisect remaining candidates for the co-required option
  make bisect CONFIG_FILE=<path> PINNED_OPTS=CONFIG_DEBUG_TEST_DRIVER_REMOVE=y
  make bisect CONFIG_FILE=<path> PINNED_OPTS=CONFIG_DEBUG_TEST_DRIVER_REMOVE=y,CONFIG_AD7405=y

── Boot canary (diagnosing silent boots) ────────────────────────────────────────

  # Patch kernel tree once, then rebuild with CANARY=1
  make canary-patch                                    # copy modules into KERNEL_TREE/drivers/misc/
  make all NO_FETCH=1 CANARY=1 CONFIGS=tinyconfig      # rebuild + boot; check for [BOOT_CANARY] in dmesg
  # Diagnose an archived BOOT_FAIL with empty dmesg
  make replay CONFIG_FILE=configs/archive_failed/kconfig-rand500config-i386-<sha>-BOOT_FAIL-timeout.config CANARY=1
  # Decision table (CANARY_EARLY= in vmstatus-*.txt):
  #   CANARY_EARLY=reached + timeout/no-console → earlycon/console broken; kernel alive
  #   CANARY_EARLY=missing                      → kernel hung before early_initcall
  #   /proc/debug_42 returns 42                 → procfs + VFS + module_init all functional

── Patch verification ───────────────────────────────────────────────────────────

  # Build with GCC + Clang across all 4 arches (default)
  make verify-patch FILES=security/landlock/fs.o

  # Before/after comparison — strongest evidence for LKML patch emails
  make verify-patch FILES=security/landlock/fs.o BASE=v7.2-rc4

  # Single compiler or restricted arch set
  make verify-patch FILES=security/landlock/fs.o COMPILER=clang
  make verify-patch FILES=security/landlock/ ARCHS="arm64 x86_64" CLEAN=1

  # Multiple files or a whole directory
  make verify-patch FILES="security/landlock/fs.o security/landlock/net.o"
  make verify-patch FILES=security/landlock/ BASE=v7.2-rc4

── Kconfig tools ───────────────────────────────────────────────────────────────

  # Static analysis: find missing 'select' in a subsystem (object-build confirm)
  make kconfig-check SUBSYSTEM=pinctrl DRIVER=pinctrl-bm1880 ARCHS=arm64 VERIFY=1

  # Exhaustive build+boot sweep — dry run first, then single driver, then full
  make kconfig-build SUBSYSTEM=pinctrl DRY_RUN=1
  make kconfig-build SUBSYSTEM=pinctrl DRIVER=pinctrl-bm1880 KERNEL_TREE=~/git/linux-dev
  make kconfig-build SUBSYSTEM=pinctrl ARCHS=arm64
endef
export HELP_TEXT

help:
	@echo "$$HELP_TEXT"

##@ Shepherd dev-cycle contract (SH-014 / SH-019)
#
# Spec: https://github.com/bboortz/shepherd/blob/main/docs/specs/dev-cycle-contract.md
#
# Kernel-test's native `build` + `test` targets need a kernel tree; they are
# too heavy for a 5-min CI gate. The dev-cycle doc flagged the prescription:
# "set build: make programs and test: make ci-test". The contract tiers below
# bypass the heavy natives and invoke `programs` + `ci-test` directly, which
# work on a clean runner. The `.shepherd.yml` test command is updated to
# `make ci-test` in the same PR.
#
# Repo has no affected-only mechanism today — `test-affected: ci-test` is the
# fast identity path. SH-024 extends with an artifact-cache-keyed (ref,config,
# toolchain) nightly kernel smoke.

.PHONY: test-affected release-artifacts \
        ci-branch ci-patch ci-release ci-nightly ci-nightly-body

# Contract entry points. test-affected is diff-aware via SH-038 (shepherd SH-036 pattern);
# release-artifacts stays as a no-op (kernel-test has no artifact).
test-affected:
	@sh scripts/test-affected.sh
release-artifacts: ; @true       # kernel-test has no artifact to promote across tiers

# Tier bodies — bypass heavy natives (build/test need kernel tree).
ci-branch: lint programs ci-test check-docs  # 5-min PR gate: lint + test-program build + framework tests + plan-doc drift (SH-055)
ci-patch:  ci-test                   # post-merge smoke (fast)

# ci-release-promote: FF main to dev + tag from VERSION (SH-029).
# Must run on `dev`. Mutates working tree; CI only.
# Logic lives in scripts/ci-release-promote.sh (KT-004): a main push rejected
# by a branch ruleset is diagnosed with the bypass remedy and leaves no
# dangling local tag; the dev checkout is always restored.
.PHONY: ci-release-promote
ci-release-promote:
	@sh scripts/ci-release-promote.sh

ci-release: ci-release-promote       # FF dev → main + tag (SH-029); kernel-test ships no release artifact
	@echo "ci-release: kernel-test ships no release artifact; tag is the release marker"

ci-nightly: ci-nightly-body
ci-nightly-body: lint ci-test        # nightly: framework self-tests only (no qemu / no cross-toolchain needed; see fix for SH-024)
