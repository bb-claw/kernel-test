---
id: KT-005
slug: uninstall-kernel
status: draft          # draft → ready → in-progress → shipped
created: 2026-12-19
owner: "@bb-claw"
branch: ""             # filled when status moves to in-progress
plan: ""               # filled when branch is cut
---

# KT-005 — `make uninstall` / `make prune-boot`: remove installed kernels completely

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

- Operator runs `make uninstall KVER=<kver>` (or `BOOT_SUFFIX=<suffix>`) to drop
  one installed kernel.
- Operator runs `make prune-boot [KEEP=N]` after a series of installs, or a
  pacman upgrade prints mkinitcpio errors for kernel-test presets.

## 3. What does success look like?

After `make uninstall` / `make prune-boot`:
`for p in /etc/mkinitcpio.d/*.preset; do …ALL_kver exists && /lib/modules/<kver> exists…; done`
finds no kernel-test debris, and `sudo mkinitcpio -P` exits 0 with zero
`==> ERROR` lines. The running kernel and distro kernels are untouched.

## 4. How urgent?

- [ ] Critical (correctness, regression, security)
- [ ] High (workflow blocker, significant quality loss)
- [x] Normal (enhancement, new feature)
- [ ] Low (nice-to-have, polish)

Not blocking (upgrades still complete), but every upgrade alert looks like a
failure and buries real mkinitcpio errors.

## 5. Happy path

```
make uninstall BOOT_SUFFIX=kt-localconfig-stable-rc-7.3.7-rc1-x86_64
# → dkms remove -k <kver>; rm vmlinuz/initramfs(+fallback)/System.map,
#   /etc/mkinitcpio.d/<suffix>.{preset,conf}, /lib/modules/<kver>;
#   grub-mkconfig; exit 0

make prune-boot KEEP=3 DRY_RUN=1
# → lists every kernel-test install except the running kernel and the 3 newest,
#   plus orphaned presets (ALL_kver missing) and half-removed kernels
#   (/lib/modules/<kver> missing); no changes
make prune-boot KEEP=3     # same set, removed; grub-mkconfig once; exit 0
```

## 6. Edge cases / failure modes

- Target is the **running kernel** (`uname -r`) → refuse, exit non-zero.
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
- `/etc/sysctl.d/99-sysrq.conf` is shared by all installs → remove only with
  the last kernel-test kernel.
- No sudo / not x86_64 → same guard as `make install`.

## 7. Out of scope

- Distro kernels (`linux61`, `linux612`, `linux73`) — pacman owns them.
- Automatic pruning from `make install` or a timer (possible follow-up once
  `prune-boot` has run safely by hand).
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

Scenario: prune-boot finds orphaned and half-removed installs
  Given a preset whose ALL_kver image is missing
  And   a kernel whose /lib/modules/<kver> is missing
  When  make prune-boot DRY_RUN=1 runs
  Then  both are listed and nothing is deleted

Scenario: distro presets are never candidates
  Given linux612.preset and linux515.preset.pacsave
  When  make prune-boot runs
  Then  neither file is listed or removed

Scenario: mkinitcpio is clean afterwards
  Given prune-boot has run
  When  mkinitcpio -P runs
  Then  it exits 0 with no "==> ERROR" lines
```

Acceptance test: `tests/ci/test_KT_005_uninstall_kernel.sh` (fake-root
fixture, no real /boot writes).

## 9. Capabilities delivered or extended

- Proposed NEW cap.install.uninstall — one command removes all artefacts of an
  installed kernel-test kernel; `prune-boot` removes orphaned/half-removed ones
  and never touches distro kernels or the running kernel. Registered in
  `docs/CAPABILITIES.md` when this story moves to `ready`.

## References

- Incident: bb-82jq 2026-12-19, pacman-upgrade after libpcap unblock (homelab).
- Current manual recipe: `lib/install.sh` ("To remove this kernel later").
- Plan: `docs/plans/KT-005-uninstall-kernel-plan.md` (at `in-progress`)
