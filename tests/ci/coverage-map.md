# dev-test Coverage Map

71 functional decision paths across 14 groups.
Fixed core (C1–C9) guarantees ≥80% coverage (62/71 paths; 61/71 without /proc/config.gz).
dev-test fails if coverage ≤ 70% or any step fails.
Updated whenever a new lib branch, config profile, or CI test is added.

| ID  | Description                                                  | Covering scenario                          | Group       |
|-----|--------------------------------------------------------------|--------------------------------------------|-------------|
| A1  | KVM available → `qemu -enable-kvm` (x86 fast boot)          | tinyconfig/x86_64 smoke (HAS_KVM=yes)      | A-pipeline  |
| A2  | KVM absent → TCG fallback (arm64/riscv always; x86 fallback) | defconfig/arm64 smoke or IS_HETZNER        | A-pipeline  |
| A3  | Build PASS → initramfs built → VM boots → tests run          | tinyconfig/x86_64 smoke                    | A-pipeline  |
| A4  | Build FAIL → vm.status shows FAIL, no boot attempted         | fixed core via C3 (test-report.sh)         | A-pipeline  |
| A5  | Build TIMEOUT (exit 124) → vm.status shows TIMEOUT           | random pool (weight 2)                     | A-pipeline  |
| A6  | BOOT=PASS → test scripts execute sequentially                | tinyconfig/x86_64 smoke                    | A-pipeline  |
| A7  | BOOT=FAIL → TEST_DONE absent, vm.status BOOT=FAIL            | fixed core via C3 (test-vm-parser.sh)      | A-pipeline  |
| A8  | NO_BUILD=1 → kernel build skipped, initramfs rebuilt         | tinyconfig/x86_64 smoke (NO_BUILD=1)       | A-pipeline  |
| B1  | Standard config (defconfig/kunit) → arch default + fragment  | defconfig/x86_64 smoke                     | B-config    |
| B2  | tinyconfig base + fragment → minimal bootable kernel          | tinyconfig/x86_64 smoke                    | B-config    |
| B3  | rand500config → tinyconfig + 500 sampled random =y lines     | random pool (weight 2)                     | B-config    |
| B4  | randdefconfig → defconfig + 300 randomly disabled options     | random pool (weight 2)                     | B-config    |
| B5  | localconfig → /proc/config.gz sourced + olddefconfig          | localconfig/x86_64 smoke (HAS_LOCAL)       | B-config    |
| B6  | NS-variant config → base config merged with namespaces.config | random pool (weight 2)                     | B-config    |
| C1  | VM serial parser: TESTS_PASS/TESTS_FAIL from TEST PASS anchors | ci-test: test-vm-parser.sh               | C-ci        |
| C2  | KUnit KTAP: ok N / not ok N lines counted from serial output  | ci-test: test-vm-parser.sh               | C-ci        |
| C3  | Report HTML generation (all config × arch → summary.html)    | ci-test: test-report.sh                    | C-ci        |
| C4  | Diff: PASS→FAIL = regression, FAIL→PASS = fix                 | ci-test: test-diff.sh                      | C-ci        |
| C5  | Snapshot: 27-field validation, ISSUES count, 20-bit taint    | ci-test: test-snapshot.sh                  | C-ci        |
| C6  | C programs: musl-gcc 4-arch build (snapshot/syscall-tests/…) | make -C tests/programs all                 | C-ci        |
| C7  | C programs: musl-clang quality gate (x86_64, -Weverything)   | make -C tests/programs all                 | C-ci        |
| D1  | arm64 TCG boot (cortex-a57, 1 G RAM, 2× TIMEOUT)             | random pool (weight 3)                     | D-crossarch |
| D2  | riscv TCG boot (qemu-system-riscv64 ≥8.x, FPU fragment)      | random pool (weight 3)                     | D-crossarch |
| D3  | i386 KVM/TCG boot — tinyconfig (busybox-i386, 32-bit off_t)   | fixed core via C7                          | D-crossarch |
| D4  | Board: U-Boot SPL Phase 1 + Phase 2 TEST_DONE anchor         | random pool (skip: HAS_BOARD absent)       | D-crossarch |
| D5  | Board: TFTP/PXE boot, kernel + DTB transfer                   | random pool (skip: HAS_BOARD absent)       | D-crossarch |
| D6  | hw-bootstrap: networkd DHCPServer + atftpd + udev relay       | random pool (skip: HAS_BOARD absent)       | D-crossarch |
| D7  | i386 KVM/TCG boot — defconfig (32-bit, full test suite)       | fixed core via C8                          | D-crossarch |
| E1  | arch test scripts (370/380/400): structure, skip guards, shellcheck           | fixed core via C9 (test-arch-scripts.sh)      | E-ci        |
| E2  | lib/common.sh helpers: setup_git_array, reset_to_fetch_head, arch helpers     | fixed core via C9 (test-common.sh)            | E-ci        |
| E3  | scripts/config-bisect.sh: filename parsing, candidate extraction, PINNED_OPTS | fixed core via C9 (test-config-bisect.sh)     | E-ci        |
| E4  | scripts/lint-context.sh: CLAUDE.md + memory/*.md line-count gate              | fixed core via C9 (test-lint-context.sh)      | E-ci        |
| E5  | Makefile variable defaults: exported names + default values                   | fixed core via C9 (test-makefile-defaults.sh) | E-ci        |
| E6  | lib/warnings.sh: extraction, FAIL-skip, cross-arch divergence, run-diff       | fixed core via C9 (test-warnings.sh)          | E-ci        |
| F1  | lib/fetch.sh: local-tag fallback, kernel version recording (fixture, no net)  | fixed core via C9 (test-fetch.sh)             | F-ns        |
| F2  | ns-variant config derivation: EFFECTIVE_CONFIG, namespaces.config merging     | fixed core via C9 (test-ns-configs.sh)        | F-ns        |
| F3  | 290–360 ns test scripts: structure, skip guards, shellcheck compliance         | fixed core via C9 (test-ns-scripts.sh)        | F-ns        |
| F4  | tests/ns/ C source + Makefile: file presence, license headers, optional build  | fixed core via C9 (test-ns-build.sh)          | F-ns        |
| G1  | Valgrind infra: script+supp file, Makefile scan/valgrind targets, -fanalyzer   | fixed core via C9 (test-valgrind.sh)          | G-valgrind  |
| G2  | BusyBox userland: pinned download, initramfs, i386 sleep, shell contract      | fixed core via C9 (test-KT-011-busybox-userland.sh)   | G-valgrind  |
| G3  | Static analysis: dead assignment guard, total_paths drift, build.sh sentinel, \r stripping | fixed core via C9 (test-static-analysis.sh) | G-valgrind |
| H1  | programs/common.mk: structural checks (thin Makefiles, flags, HOST_ONLY, nolibc) + x86_64 compile | fixed core via C9 (test-programs-build.sh) | H-programs |
| H2  | tests/ns/ Makefile: FLAGS_ONLY=1, common.mk include, Clang gate, C17 + extended warnings | fixed core via C9 (test-programs-build.sh) | H-programs |
| I1  | build.sh bad arch: exits non-zero, INFRA_FAIL written before die() — stale PASS overwritten | fixed core via C9 (test-build-errors.sh)    | I-build-errors |
| I2  | build.sh missing kernel tree: exits non-zero, INFRA_FAIL written before die()              | fixed core via C9 (test-build-errors.sh)    | I-build-errors |
| I3  | build.sh missing GCC: exits non-zero, INFRA_FAIL written before die()                      | fixed core via C9 (test-build-errors.sh)    | I-build-errors |
| M1  | monitor --once exits 0 with no active run (absent build dir)                                | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| M2  | monitor --once output contains BUILDS and TESTS section headers                             | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| M3  | build sentinel for combo not in run-plan → filtered from active display (combo filter)      | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| M4  | build sentinel older than .run-plan → filtered from active display (mtime filter)           | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| M5  | valid in-plan build sentinel newer than .run-plan → shown as active build                   | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| M6  | test sentinel for combo not in boot-plan → filtered from active test display                | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| M7  | stale test sentinel older than .run-plan → filtered from active test display                | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| M8  | valid in-plan test sentinel newer than .run-plan → shown as active test                     | fixed core via C9 (test-monitor.sh)         | J-monitor      |
| I4  | build.sh: .build-active not written when script exits before sentinel line (bad arch)       | fixed core via C9 (test-build-sentinel.sh)  | L-sentinel     |
| I5  | build.sh: base EXIT trap cleans .build-active + writes LINKER= on post-sentinel failure     | fixed core via C9 (test-build-sentinel.sh)  | L-sentinel     |
| I6  | build.sh rand500config: compound EXIT trap cleans sentinel after make randconfig fails      | fixed core via C9 (test-build-sentinel.sh)  | L-sentinel     |
| I7  | build.sh kunitrandconfig: compound EXIT trap cleans sentinel after make randconfig fails    | fixed core via C9 (test-build-sentinel.sh)  | L-sentinel     |
| K1  | CCACHE_DIR resolves to shared path when SHARED_CCACHE_DIR exists                            | fixed core via C9 (test-ccache-share.sh)    | K-ccache       |
| K2  | CCACHE_DIR falls back to local cache/ when SHARED_CCACHE_DIR absent                         | fixed core via C9 (test-ccache-share.sh)    | K-ccache       |
| K3  | make ccache-init is idempotent: ccache.conf unchanged on second run                         | fixed core via C9 (test-ccache-share.sh)    | K-ccache       |
| K4  | ccache-init writes exactly max_size=30G, sloppiness, compression_level; keeps objects       | fixed core via C9 (test-ccache-share.sh)    | K-ccache       |
| N1  | install.sh: BOOT_SUFFIX has kt- prefix for stable-rc kernel                                 | fixed core via C9 (test-install-versioned-names.sh) | N-install |
| N2  | install.sh: BOOT_SUFFIX includes full version (sublevel + extraversion, not major.minor)    | fixed core via C9 (test-install-versioned-names.sh) | N-install |
| N3  | GRUB glob vmlinuz-*config*-x86_64 matches new kt- files and legacy short-named files        | fixed core via C9 (test-install-versioned-names.sh) | N-install |
| N4  | GRUB glob does not match distro kernels (vmlinuz-6.12-x86_64 etc.)                          | fixed core via C9 (test-install-versioned-names.sh) | N-install |
| O1  | install-fast fails when bzImage does not exist                                               | fixed core via C9 (test-install-fast.sh)    | O-install-fast |
| O2  | install-fast fails when /boot target file absent (make install not yet run)                  | fixed core via C9 (test-install-fast.sh)    | O-install-fast |
| O3  | install-fast copies bzImage to existing target file (no mkinitcpio, no grub-mkconfig)        | fixed core via C9 (test-install-fast.sh)    | O-install-fast |
| O4  | install-fast BOOT_SUFFIX uses kt- prefix and full version for stable-rc tree                 | fixed core via C9 (test-install-fast.sh)    | O-install-fast |
| O5  | explicit BOOT_SUFFIX env var overrides derived version (bisect use case)                     | fixed core via C9 (test-install-fast.sh)    | O-install-fast |
