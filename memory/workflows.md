# Workflows & Make Commands
## Variables

| Variable | Default | Override example |
|---|---|---|
| `KERNEL_TREE` | `../linux` | `KERNEL_TREE=~/git/linux-stable` |
| `DATA_REPO` | `~/git/kernel-test-data` | `DATA_REPO=~/git/other-data` (or override in `local.mk`) |
| `STABLE_KERNEL_TREE` | `~/git/linux-stable` | — |
| `STABLE_RELEASE` | _(none)_ | `STABLE_RELEASE=7.1` |
| `TAG` | _(none)_ | `TAG=v7.2-rc2` (used by `make checkout` only) |
| `ARCHS_ALL` | `x86_64 i386 arm64 riscv` | fixed constant; not user-settable; exported to scripts for filename parsing |
| `ARCHS` | `$(ARCHS_ALL)` | `ARCHS=x86_64` |
| `CONFIGS` | all 9 profiles | `CONFIGS=defconfig` |
| `TIMEOUT` | `360` | `TIMEOUT=600` |
| `BUILD_TIMEOUT` | `1800` | `BUILD_TIMEOUT=0` (no limit — use for localconfig) |
| `NO_FETCH` | `0` | `NO_FETCH=1` |
| `NO_BUILD` | `0` | `NO_BUILD=1` |
| `V` | `0` | `V=1` |
| `DMESG_LABEL` / `SNAPSHOT` | `mainline` / `1` | `DMESG_LABEL=stable`; `SNAPSHOT=0` skips the snapshot step (both `make dmesg` only) |
| `KEEP` / `YES` / `KVER` | `5` / `0` / _(none)_ | `make uninstall`/`list-kernels`: KEEP = bootable kt kernels kept (running counted); `YES=1` skips `[y/N]`; `KVER=<uname -r>` or `BOOT_SUFFIX=` selects one kernel |
| `LABEL` | _(auto)_ | `LABEL=longterm` — auto: STABLE_RELEASE→stable, linux-next→linux-next, else mainline |
| `STABLE_RC_BRANCH` | _(from preset)_ | Branch for `make fetch-stable-rc`; set in `presets/kernel-test-stable-rc.mk` |
| `SUBSYSTEM` | _(none)_ | `SUBSYSTEM=pinctrl` — required by `make kconfig-check/kconfig-build` |
| `DRIVER` | _(none)_ | `DRIVER=pinctrl-bm1880` — restrict kconfig-check/kconfig-build to one driver |
| `DRY_RUN` | `0` | `DRY_RUN=1` — print bisect candidate list + time estimate, or kconfig-build list, without building |
| `GATE_CFGS` | _(none)_ | `GATE_CFGS=CONFIG_X,CONFIG_Y` — extra gate symbols for drivers inside nested `if` blocks |
| `PINNED_OPTS` | _(none)_ | `PINNED_OPTS=CONFIG_X,CONFIG_Y` — options injected into every bisect step but not baseline |
| `CANARY` | `0` | `CANARY=1` — inject `CONFIG_BOOT_CANARY=y`+`CONFIG_DEBUG_42=y`; requires prior `make canary-patch` |
| `FILES` | _(none)_ | `FILES=security/landlock/fs.o` — required by `make verify-patch`; space-separated `.o` files or dirs |
| `BASE` | _(none)_ | `BASE=v7.2-rc4` — git ref for "before" state in `make verify-patch` before/after mode |
| `COMPILER` | `both` | `COMPILER=gcc\|clang\|both` — compiler selection for `make verify-patch` |
| `VERIFY_ARCHS` | `$(ARCHS)` | Architectures for `make verify-patch`; defaults to `ARCHS` so `ARCHS=x86_64` works as a shorthand |
| `TOPIC` / `SERIES` / `FORCE` / `PATCH_DIR` | _(all)_ / _(newest with an rc)_ / `0` / `~/git/linux-dev/.work` | `make patch-rc` (KT-019): one patch / `SERIES=7.3` / repeat a finished check / patch notes |
| `CLEAN` | `0` | `CLEAN=1` — force clean rebuild of each build dir in `make verify-patch` |
| `BOARD_CONFIG` | `vf2config` | Config profile for `make hw*` targets |
| `BOARD_ARCH` | `riscv` | Arch for `make hw*` targets |
| `BOARD_TTY` | `/dev/ttyUSB0` | USB-UART device for `make hw-test` / `make hw` |
| `BOARD_DTB` | `jh7110-starfive-visionfive-2-v1.2a` | DTB filename (no .dtb) built from kernel tree and copied to `tftp/vf2.dtb` by `make hw-deploy`; v1.3B users: `jh7110-starfive-visionfive-2-v1.3b` |
| `TFTP_DIR` | `$(CURDIR)/tftp` | Local TFTP root; gitignored; auto-created by `make hw-deploy` |
| `HW_TIMEOUT` / `HW_PRE_BOOT_TIMEOUT` | `120` / `90` | Board capture timeout (U-Boot+TFTP+kernel+tests) and pre-boot U-Boot wait; both separate from `TIMEOUT` (QEMU) |
| `HW_IFACE` | `eno1` | Ethernet interface for isolated test network (`make hw-bootstrap`) |
| `HW_HOST_IP` / `HW_DHCP_RANGE` | `192.168.100.1` / `.100–.200` | Static IP on `HW_IFACE` (TFTP next-server); DHCP pool for the board |
| `HW_RELAY` / `HW_RELAY_VID` / `HW_RELAY_PID` | `/dev/vf2-relay` / `1a86` / `7523` | USB relay for `board_reset`: stable udev symlink, USB VID:PID (CH340 defaults); override in `local.mk` (e.g. CP210x: `10c4`/`ea60`) |
| `HW_SHELLY` / `HW_SHELLY_ID` / `HW_SHELLY_OFF_SECS` / `HW_SHELLY_NETRC` | _(none)_ / `0` / `5` / _(none)_ | Optional (KT-018): Shelly that power-cycles the board before each board test, instead of the relay; a failure stops the run; `make hw-power-cycle` = only that; `HW_SHELLY=` = off for one run |
| `SEED` / `BUDGET` | _(none)_ / `300` | `make dev-test`: SEED=N reproducible random draw; BUDGET=N overrides 300s time cap |
| `LKML_MAILDIRS` / `DAYS` / `VM_SMP` | _(none)_ / `14` / `1` (focusconfig `2`) | `make lkml-scan`: maildir globs, set in `local.mk`; `VM_SMP` = CPUs per VM |
| `NO_PERF_BUILD` | `0` | `NO_PERF_BUILD=1` — skip `make perf-build` on hosts where `make bootstrap` has not been run |
| `SHARED_CCACHE_DIR` / `SHARED_CCACHE_MAX_SIZE` / `CCACHE_TUNE` / `TIDY_AGE_DAYS` | `~/git/kernel-test-ccache` / `30G` (shared; local fallback `25G`) / `1` / `14` | shared dir auto-detected; sets `CCACHE_DIR`+30G cap when present; `TUNE=0` disables `time_macros`+zstd+`CCACHE_BASEDIR`; `TIDY_AGE_DAYS`=age cutoff for `make tidyup`; override in `local.mk` |
| `MIN_BUILD_SPACE_GB` / `MIN_CACHE_SPACE_GB` | `5` | disk space thresholds (GB) checked by `make preflight`; override in `local.mk` |
| `USE_LLD` | `1` | `USE_LLD=0` disables LLD auto-detect (forces BFD); override in `local.mk` for hosts with linker issues |
| `NO_CONFIG_CACHE` | `0` | `NO_CONFIG_CACHE=1` — skip config cache check; force fresh `kmake <base-config>`; new output still written to cache (mirrors `CCACHE_RECACHE=1`) |
| `PARALLEL_BUILDS` | `4` | `PARALLEL_BUILDS=2` — lower on <8-core hosts; tier-0 bases complete before tier-1 dependents; per-build `-j` = `nproc/min(PARALLEL_BUILDS, BUILD_TOTAL)` (floor 2) — small runs get more slots; override in `local.mk` |
| `PARALLEL_VMS` | `4` | `PARALLEL_VMS=2` — lower on hosts with <8G RAM; each VM uses 512M–1G RAM (4 VMs ≈ 3G); override in `local.mk` |
`KERNEL_TREE` and `DATA_REPO` are made absolute at parse time. When `STABLE_RELEASE` is set, `KERNEL_TREE` is automatically overridden to `STABLE_KERNEL_TREE`.

## Common Workflows

### Full pipeline variants

```sh
make fetch                                            # auto-dispatches: mainline/stable/stable-rc by preset
make fetch-next                                       # linux-next only (kernel-test-next clone)
make checkout TAG=v7.2-rc2 KERNEL_TREE=~/git/linux-stable  # pin specific version
make all NO_FETCH=1                                   # run after pin (all configs + archs)
make monitor                                          # live KPI dashboard (separate terminal); shows active builds/tests, -j, cc1/load/mem, live cache hit%, delta vs last run
make smoke                                            # tinyconfig kunitconfig, preset auto-selected
make full                                             # defconfig tinyconfig kunitconfig randdefconfig rand500config (base-first order for sibling reuse)
make ns-smoke                                         # tinynsconfig kunitnsconfig (requires make bootstrap)
make ns-full                                          # defnsconfig tinynsconfig kunitnsconfig randdefnsconfig rand500nsconfig (base-first order)
make extended                                         # perf-build first (so status is in both reports), then full + ns-full; all phases run even on partial failure; exit non-zero if any failed; report.sh sentinel merges both phases into one 10-config summary.txt
make focus-weekly                                     # KT-020: fetch + focusconfig + lkml-scan + feedback; make focus = without fetch/scan; make laptop-check [NO_STORE=1] = laptop devices on the running kernel → DATA_REPO/laptop/ (KT-021; our tooling never suspends the laptop)
make local                                            # localconfig x86_64, no build timeout; follow with make install-fast for bisect (bzImage-only copy, skips mkinitcpio)
make all NO_FETCH=1 CONFIGS=tinyconfig ARCHS=x86_64  # single config/arch
make all NO_FETCH=1 NO_BUILD=1 CONFIGS=tinyconfig    # fast iteration (no rebuild)
make programs                                         # rebuild C test binaries (tests/programs/ + tests/ns/) without system packages; auto-runs in make all
make perf-build                                       # build tools/perf; writes build/perf/build.status; NO_PERF_BUILD=1 to skip; Debian deps via make bootstrap
make hw-bootstrap [DRY_RUN=1]                         # install dnsmasq/networkd/udev for board testing (needs sudo)
make hw-deploy                                        # copy kernel+initramfs to TFTP_DIR (default: ./tftp/)
make hw-test BOARD_TTY=/dev/ttyUSB0                  # capture serial; hardware equivalent of make test; fails if the board booted another kernel than the built one, or if another program (picocom) has the port open
make hw BOARD_TTY=/dev/ttyUSB0                        # build → programs → hw-deploy → hw-test → report; a failed build skips the board
make hw-full BOARD_TTY=/dev/ttyUSB0                   # build → programs → test (QEMU) → hw-deploy → hw-test → report
make ccache-init                                      # create/configure ~/git/kernel-test-ccache/ (30G, idempotent)
make ccache-status                                    # show active CCACHE_DIR + --show-stats
```
`make fetch` dispatches: `LINUX_NEXT=1` → error; `STABLE_RC_BRANCH` set → branch reset; `STABLE_RELEASE` set → stable tag; else → mainline rc tag. Falls back to local tags on TLS errors. Update `STABLE_RC_BRANCH` in `presets/kernel-test-stable-rc.mk` when the series bumps. Per-series pinned clones: `kernel-test-stable-rc-7.1` (linux-7.1.y) and `kernel-test-stable-rc-7.2` (linux-7.2.y); rolling clone tracks linux-7.2.y.
### Regression diff / baseline

```sh
make diff                                             # newest run (by stamp) vs its previous run
make diff OLD=reports/mainline-...-rc1 NEW=reports/mainline-...-rc2
make baseline [RUN=<dir>] [BASELINE_SERIES=1]         # pin newest run of this clone's label → reports/baseline-<label>[-<series>]
```

`lib/diff.sh` compares per-test: `PASS→FAIL` = regression, `FAIL→PASS` = fix. "Previous run" (auto-diff, warnings, bare `make diff`) = newest *earlier* run with the same label read verbatim from the dir name (`stable-rc`, `next`, …), same series first (`report_prev_run`, KT-006).

### Warning analysis

```sh
make warnings                                         # (re-)analyse warnings from existing build/ logs; writes to latest report dir
make warnings-baseline                                # same, reports/warnings-baseline-<label>; report.sh/warnings.sh use only the run's own label pin (KT-007)
```

`lib/warnings.sh` runs automatically at the end of every `make all`/`make smoke`/`make full`/`make ns-smoke`. Writes per-combo `warnings-<config>-<arch>.txt`, `warnings-summary.txt` (counts + divergence vs x86_64 + new/fixed vs prev run), `warnings-diff-prev.txt`. Informational only.

### Config archive
```sh
make config-archive   # scan DATA_REPO/reports/, populate DATA_REPO/configs/archive_{passed,failed}/; auto-commits to data repo
```
**Cross-source index:** `make consolidate-index` — merge per-source `archive_failed/index.txt` → `DATA_REPO/consolidation/index.{txt,html}`. Copy each machine's index to `DATA_REPO/consolidation/<label>/archive_failed/index.txt`.

### Replay an archived config
```sh
make replay CONFIG_FILE=configs/archive_passed/kconfig-tinyconfig-x86_64-v7.2-rc2-<sha256>.config
make replay CONFIG_FILE=configs/archive_failed/kconfig-randconfig-x86_64-v7.2-rc2-<sha256>-BUILD_FAIL.config
```
Parses `config` and `arch` from filename; copies archived `.config`, runs `olddefconfig`, continues normal pipeline.

### Config bisect
```sh
make bisect CONFIG_FILE=~/git/kernel-test-data/configs/archive_failed/kconfig-rand500config-i386-<ver>-<sha>-BOOT_FAIL-timeout.config DRY_RUN=1
make bisect CONFIG_FILE=<path>
# Multi-pass: pin first suspect, bisect remaining candidates
make bisect CONFIG_FILE=<path> PINNED_OPTS=CONFIG_DEBUG_TEST_DRIVER_REMOVE=y
make bisect CONFIG_FILE=<path> PINNED_OPTS=CONFIG_X=y,CONFIG_Y=y
```

Binary-searches candidate options (archived − tinyconfig+bootability baseline) in ~8 cycles.
Result types: `single` (confirmed alone), `suspect` (needs co-required option → use PINNED_OPTS),
`interaction` (both halves pass → reports minimum known failing set).
Artifacts in `bisect/<timestamp>-<config>-<arch>-<sha256>/` (gitignored); an interrupted run starts over. Only `BOOT_FAIL`, `BUILD_FAIL`, `BUILD_TIMEOUT`.
Multi-pass tip: when `interaction` occurs, use the archived minimum-set config as the new
`CONFIG_FILE` and pin the most suspicious option as `PINNED_OPTS`; repeat until single confirmed.
The archived `-bisect-from-<sha>` suffix is always one level only (chaining is stripped).

### Kconfig subsystem sweep / boot canary

```sh
make kconfig-build SUBSYSTEM=pinctrl DRY_RUN=1     # list options; omit DRY_RUN=1 to build+boot each
make canary-patch && make all CANARY=1 CONFIGS=tinyconfig ARCHS=x86_64  # diagnose silent boots
```
### Patch verification / dmesg

```sh
make verify-patch FILES=security/landlock/fs.o [BASE=v7.2-rc4] [COMPILER=clang] [CLEAN=1]
make dmesg [DMESG_LABEL=stable] [SNAPSHOT=0]  # capture+analyse+snapshot host kernel
make valgrind                                   # build + run all C programs AND ns-* subcommands under Valgrind; EPERM→skip, exit 99→fail
```
`BASE=` before/after comparison via git worktree; Clang needs `clang`+`lld`+`llvm`. **Rule:** Always use `make all NO_FETCH=1 ...` not chained targets.
**CI/preflight/dev-test:** `make preflight` — validate host compiler, cross-compilers per `ARCHS`, QEMU binaries, disk space; auto-runs at `make build`. `make lint` — Tier 1 (bash -n, shellcheck bash+sh, context sizes + Claude context wiring/48 KB launch budget, test-inventory, design doc). `make ci-test` — Tier 2 (tests/ci/test-*.sh, no kernel/QEMU). `make ci` — full pipeline locally (lint → programs → ci-test, i386 excluded). GitHub Actions: secret scan, then `lint → programs → ci-test` on every PR to `main`; ubuntu-22.04 runner; i386 excluded (gcc-multilib conflicts with aarch64/riscv cross-compilers on Ubuntu). `make dev-test` — ≤6-min branch gate; >70% of 52 paths; SEED=N replays, BUDGET=N cap; `make hook-dev-test` toggles pre-push opt-in. `make bug-hunt` — 3 high-severity bugs; results in `bug-hunt/`; MAX_MINUTES=30, MAX_TURNS=80; requires `claude` CLI.
**Operational:** `make list-kernels` + `make uninstall` (KT-005) for /boot cleanup — never touches distro/pacman-owned/running kernels or `99-sysrq.conf`; `make clean` on tree switch (also deletes BusyBox — use `make tidyup` for routine cron-safe reclaim: drops regenerable build/scratch >`TIDY_AGE_DAYS`, keeps BusyBox, `DRY_RUN=1` previews); `GCC=gcc-15` for stable kernels pre-GCC 16; **Stable-rc is not a tag** — `v7.2.1-rc1` is the rolling `linux-7.2.y` branch tip; use `make fetch-stable-rc`.
