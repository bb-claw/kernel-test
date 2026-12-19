---
id: KT-005
slug: uninstall-kernel
status: in-progress    # draft → ready → in-progress → shipped
created: 2026-12-19
owner: "@bb-claw"
branch: "feat/KT-005-uninstall-kernel"
plan: "docs/plans/KT-005-uninstall-kernel-plan.md"
---

# KT-005 — `make uninstall` / `make list-kernels`: remove installed kernels completely, keep the newest 5

**Proposal.** For the maintainer who installs test kernels on the laptop with
`make install`: today removal is a printed recipe (`lib/install.sh` "To remove
this kernel later") run by hand, and it is routinely done half-way. On bb-82jq
on 2026-12-19 a routine `pacman -Syu` ran `mkinitcpio -P` over **17 presets
whose `/boot/vmlinuz-*` was gone** and **5 kernels whose `/lib/modules/<kver>`
was gone** (vmlinuz + initramfs + preset still present, unbootable), producing
`==> ERROR … must be readable` / `not a valid kernel module directory` and
pacman's `error: command failed to execute correctly` on every kernel, firmware
or mkinitcpio-hook upgrade. Cleaned by hand (59 files, backup
`~/backup-boot-cleanup-2026-12-19.tar.gz`). This story makes removal one
command and makes leftover debris detectable, so it never builds up again.

## 1. Who is the operator/user?

The kernel-test maintainer on an Arch/Manjaro laptop who installs a new
stable-rc kernel every few days with `make install` and wants old ones gone
without remembering seven paths.

## 2. When does the story fire?

- Operator runs `make uninstall` after a series of installs, or when a pacman
  upgrade prints mkinitcpio errors for kernel-test presets: it removes all
  debris and every healthy kernel-test kernel beyond the newest `KEEP`
  (default **5**, the running kernel counted among them).
- Operator runs `make uninstall BOOT_SUFFIX=<suffix>` (or `KVER=<kver>`) to drop
  one installed kernel; refused if it would leave fewer than `KEEP` healthy
  kernel-test kernels (lower `KEEP=` explicitly to override).
- Operator runs `make list-kernels` to see every kernel on the system (distro,
  kernel-test, debris, leftover modules), which one is running, which one GRUB
  boots by default, and what `make uninstall` would keep or remove. Read-only,
  no sudo.

## 3. What does success look like?

After `make uninstall`:
`for p in /etc/mkinitcpio.d/*.preset; do …ALL_kver exists && /lib/modules/<kver> exists…; done`
finds no kernel-test debris, and `sudo mkinitcpio -P` exits 0 with zero
`==> ERROR` lines. The running kernel and distro kernels are untouched, and at least
`min(KEEP, installed)` healthy kernel-test kernels remain (default 5, running
kernel included).

## 4. How urgent?

- [ ] Critical (correctness, regression, security)
- [ ] High (workflow blocker, significant quality loss)
- [x] Normal (enhancement, new feature)
- [ ] Low (nice-to-have, polish)

Not blocking (upgrades still complete), but every upgrade alert looks like a
failure and buries real mkinitcpio errors.

## 5. Happy path

```
make uninstall DRY_RUN=1
# → keep set: running kernel + newest healthy kt kernels up to KEEP=5 (version
#   order); remove set: every other kt kernel, plus orphaned presets (ALL_kver
#   missing), half-removed kernels (/lib/modules/<kver> missing) and leftover
#   /lib/modules/<kver> dirs (no kernel image, not owned by pacman); no changes
make uninstall             # same plan, [y/N] prompt (YES=1 skips it), removed;
                           # grub-mkconfig once; exit 0

make list-kernels
# → one row per kernel: name, kver, owner (pacman pkg | kernel-test | none),
#   state (running / healthy / half-removed / orphan / leftover-modules),
#   GRUB default marker, size, and KEEP/REMOVE under the current KEEP

make uninstall BOOT_SUFFIX=kt-localconfig-stable-rc-7.3.7-rc1-x86_64 KEEP=4
# → for each `dkms status -k <kver>` entry: dkms remove <mod>/<ver> -k <kver>;
#   rm vmlinuz/initramfs(+fallback)/System.map,
#   /etc/mkinitcpio.d/<suffix>.{preset,conf}, /lib/modules/<kver>;
#   grub-mkconfig; exit 0
```

## 6. Edge cases / failure modes

- Target is the **running kernel** (`uname -r`) → refuse, exit non-zero. The
  running kernel is never removed, whatever `KEEP` is.
- Single-target removal would leave fewer than `KEEP` healthy kt kernels →
  refuse, exit non-zero, print the `KEEP=` override. Debris (orphan /
  half-removed) is never subject to the floor: it is unbootable anyway.
- Fewer than `KEEP` healthy kt kernels installed → only debris is removed.
- Two suffixes share one `/lib/modules/<kver>` (same version installed under two
  labels, or a reinstall) → the modules dir is removed only with the last
  preset that references it.
- Running a non-kt (distro) kernel → keep set is simply the newest `KEEP`.
- Preset not created by kernel-test (distro `linux*.preset`, `*.pacsave`) →
  never touched; only presets whose `ALL_config` points at a kernel-test
  generated `.conf` (or whose name matches the `kt-*` / legacy kernel-test
  naming) are candidates.
- Legacy names from before versioned boot filenames (`localconfig.preset`,
  `tinyconfig-stable-rc-7.2-x86_64.preset`, `stable-rc-7.2.preset`, …) must be
  recognised as orphans when their image is gone.
- Half-removed kernel (image present, modules gone) → treated as removable.
- GRUB `saved_entry` points at a removed kernel → warn and print the
  `grub-set-default` command; do not change the default silently.
- Last kernel-test kernel removed → also remove `/etc/grub.d/06_kernel-test`.
- `/etc/sysctl.d/99-sysrq.conf` → **never removed** (also useful on distro
  kernels).
- No sudo / not x86_64 → same guard as `make install`.
- Leftover modules: a `/lib/modules/<kver>` dir is removed (after
  `dkms remove` for that kver) when **all** hold: not owned by any pacman
  package (`pacman -Qqo`), no `/boot/vmlinuz-*` reports that kver
  (`file -bL`), no preset (kt or distro) resolves to it, and it is not
  `uname -r`. Covers removed kt kernels and old distro kernels whose DKMS
  builds stayed behind. Never counts toward `KEEP`.
- `pacman` not available → leftover modules are listed, never removed
  (ownership cannot be proven).

## 7. Out of scope

- Distro kernels (`linux61`, `linux612`, `linux73`) — pacman owns them.
- Automatic pruning from `make install` or a timer (possible follow-up once
  `make uninstall` has run safely by hand).
- A separate `make prune-boot` target — folded into argument-less
  `make uninstall` (one verb, one help line).
- libvirt or other non-boot cleanup.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: uninstall removes every artefact of one kernel
  Given a fake root with an installed kernel-test kernel <suffix>/<kver>
  When  make uninstall BOOT_SUFFIX=<suffix> runs against it
  Then  vmlinuz, initramfs, fallback, System.map, preset, conf and /lib/modules/<kver> are gone
  And   grub-mkconfig ran once

Scenario: running kernel is refused
  Given <kver> equals uname -r
  When  make uninstall KVER=<kver> runs
  Then  it exits non-zero and removes nothing

Scenario: default run keeps the newest 5 including the running kernel
  Given 8 healthy kt kernels 7.3.1-rc1 … 7.3.8-rc1 and uname -r is 7.3.2-rc1
  When  make uninstall runs with no KEEP
  Then  7.3.2-rc1, 7.3.5-rc1, 7.3.6-rc1, 7.3.7-rc1 and 7.3.8-rc1 remain
  And   7.3.1-rc1, 7.3.3-rc1 and 7.3.4-rc1 are removed
  And   grub-mkconfig ran once

Scenario: single uninstall is refused below the KEEP floor
  Given exactly 5 healthy kt kernels
  When  make uninstall BOOT_SUFFIX=<oldest> runs without KEEP
  Then  it exits non-zero, names the KEEP= override and removes nothing

Scenario: uninstall finds orphaned and half-removed installs
  Given a preset whose ALL_kver image is missing
  And   a kernel whose /lib/modules/<kver> is missing
  When  make uninstall DRY_RUN=1 runs
  Then  both are listed and nothing is deleted
  And   neither counts toward KEEP

Scenario: distro presets are never candidates
  Given linux612.preset and linux515.preset.pacsave
  When  make uninstall runs
  Then  neither file is listed or removed

Scenario: shared modules dir survives until its last preset goes
  Given two presets whose kernel version is the same <kver>
  When  one of them is uninstalled
  Then  /lib/modules/<kver> still exists

Scenario: last kt kernel removes the GRUB script but keeps sysrq
  Given one kt kernel installed and KEEP=0 and it is not running
  When  make uninstall runs
  Then  /etc/grub.d/06_kernel-test is gone
  And   /etc/sysctl.d/99-sysrq.conf still exists

Scenario: leftover modules are removed
  Given /lib/modules/7.3.6-rc1-localconfig+ with no image, no preset, no pacman owner
  And   /lib/modules/7.3.9-1-MANJARO owned by pacman package linux73
  When  make uninstall runs
  Then  the localconfig dir is gone and the MANJARO dir still exists

Scenario: list-kernels shows every kernel without changing anything
  Given distro, healthy kt, orphan, half-removed and leftover-modules entries
  When  make list-kernels runs
  Then  each appears once with its owner and state, the running kernel is marked
  And   the KEEP/REMOVE column matches what make uninstall DRY_RUN=1 prints
  And   the fake root is byte-identical afterwards

Scenario: no mkinitcpio debris afterwards
  Given make uninstall has run
  When  the debris scan (and on a real host mkinitcpio -P) runs
  Then  no kt preset lacks its image or modules dir and mkinitcpio has no "==> ERROR"
```

Acceptance test: `tests/ci/test-KT-005-uninstall-kernel.sh` (fake-root
fixture, no real /boot writes; `mkinitcpio -P` checked by hand on the laptop).

## 9. Capabilities delivered or extended

- Proposed NEW cap.install.uninstall — one command removes all artefacts of an
  installed kernel-test kernel; with no target it removes orphaned and
  half-removed kernels and every healthy kt kernel beyond the newest `KEEP`
  (default 5, running kernel included), and never touches distro kernels or the
  running kernel; leftover unowned `/lib/modules` dirs are removed too.
- Proposed NEW cap.install.list-kernels — `make list-kernels` lists every kernel
  on the system with owner, state, running/GRUB-default markers and the
  uninstall plan; read-only. Both registered in
  `docs/CAPABILITIES.md`.

## References

- Incident: bb-82jq 2026-12-19, pacman-upgrade after libpcap unblock (homelab).
- Current manual recipe: `lib/install.sh` ("To remove this kernel later").
- Plan: `docs/plans/KT-005-uninstall-kernel-plan.md` (at `in-progress`)
