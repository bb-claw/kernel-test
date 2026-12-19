# KT-005 — uninstall-kernel: plan

**Story**: [`docs/stories/KT-005-uninstall-kernel.md`](../stories/KT-005-uninstall-kernel.md)
**Branch**: `feat/KT-005-uninstall-kernel`
**Status**: shipped  # in-progress → shipped

---

## Situation

`make install` writes seven artefacts per kernel (vmlinuz, initramfs, System.map,
preset, conf, `/lib/modules/<kver>`, DKMS builds) plus two shared ones
(`/etc/grub.d/06_kernel-test`, `/etc/sysctl.d/99-sysrq.conf`). Removal is a
printed recipe that is routinely done half-way; on 2026-12-19 this left 17
orphaned presets and 5 half-removed kernels that made every `mkinitcpio -P`
(pacman hook) fail. A new stable-rc kernel is installed every few days, so
without retention `/boot` grows unbounded.

---

## Problems to solve

1. **No removal command** — the manual recipe is skipped or done partially.
2. **Debris is invisible** — orphaned presets / half-removed kernels only show
   up as pacman hook errors days later.
3. **No retention policy** — nothing keeps the set bounded at a safe floor.
4. **Leftover modules** — `/lib/modules/<kver>` dirs outlive their kernel
   (≈227 MB each for localconfig) and nothing removes them.
5. **No overview** — no command shows which kernels exist, who owns them, and
   which one runs / boots next.

---

## Goals

One-to-one with the story's Gherkin scenarios.

1. Single uninstall removes every artefact of one kernel; grub-mkconfig once.
2. Running kernel is refused.
3. Default run keeps the newest 5 including the running kernel.
4. Single uninstall is refused below the KEEP floor.
5. Orphaned and half-removed installs are listed (DRY_RUN) and do not count toward KEEP.
6. Distro presets (`linux*.preset`, `*.pacsave`) are never candidates.
7. A `/lib/modules/<kver>` shared by two presets survives until its last preset goes.
8. Last kt kernel removal removes `06_kernel-test`; `99-sysrq.conf` is never removed.
9. Leftover unowned, unreferenced `/lib/modules/<kver>` dirs are removed; pacman-owned ones never.
10. `make list-kernels` lists every kernel with owner/state/markers, matches the
    uninstall plan, changes nothing.
11. Post-run debris scan is empty (and `mkinitcpio -P` is clean on the real host).

---

## Scope

Files / components changed:
- `lib/boot-kernels.sh` — **new**, sourced library: discover → classify → plan
  (pure functions over `$ROOT`, no writes). Shared by both entry points so the
  list and the uninstall plan can never disagree.
- `lib/uninstall.sh` — **new**. Prints the plan, prompts, executes.
- `lib/list-kernels.sh` — **new**. Prints the table; read-only, no sudo.
- `Makefile` — `uninstall` + `list-kernels` targets + `.PHONY`; `KEEP ?= 5`;
  passes `BOOT_SUFFIX`, `KVER`, `KEEP`, `DRY_RUN`, `YES`; help lines.
- `lib/install.sh` — replace the "To remove this kernel later" recipe with
  `make uninstall BOOT_SUFFIX=<suffix>`; no behaviour change otherwise.
- `tests/ci/test-KT-005-uninstall-kernel.sh` — **new**; fake-root acceptance test.
- `docs/CAPABILITIES.md` — register `cap.install.uninstall`.
- `docs/stories/INDEX.md`, story front-matter — status / branch / plan.
- `README.md`, `memory/workflows.md` (KEEP, KVER, YES vars; target),
  `memory/project.md` (Key decision row), `CLAUDE.md` Key Commands line.

No changes to: `lib/install-fast.sh`, `06_kernel-test` script content, distro
presets, GRUB `saved_entry`.

---

## Non-goals

- Distro kernels — pacman owns them.
- Auto-prune from `make install` or a timer (follow-up after manual use).
- Removing `/etc/sysctl.d/99-sysrq.conf` — decided: never (useful on distro
  kernels too).
- Removing distro kernels or pacman-owned module dirs.
- `/boot/OLD`, `/boot/HELLOWORLD` and other hand-made content.

---

## Design

### Interface

```
make uninstall [KEEP=5] [DRY_RUN=1] [YES=1]           # prune: debris + beyond KEEP
make uninstall BOOT_SUFFIX=<suffix> [KEEP=N]           # one kernel
make uninstall KVER=<uname -r string> [KEEP=N]         # one kernel (all suffixes with that kver)
make list-kernels [KEEP=5]                             # read-only overview
```

One target instead of `uninstall` + `prune-boot`: same engine, and the
argument-less form is the one the operator reaches for after a pacman error.

### Fake-root seam (testability)

All paths go through `ROOT=${KT_UNINSTALL_ROOT:-}` (`$ROOT/boot`,
`$ROOT/etc/mkinitcpio.d`, `$ROOT/lib/modules`, `$ROOT/etc/grub.d`,
`$ROOT/etc/sysctl.d`), same idea as `BOOT_DIR` in `install-fast.sh`. External
commands (`sudo`, `uname`, `dkms`, `grub-mkconfig`, `grub-editenv`, `file`,
`pacman`) are
called by name so the test can shadow them with PATH stubs that log their
argv to a file. `KT_UNINSTALL_ROOT` is never set by the Makefile.

### Discovery — which presets are kernel-test's

A preset in `/etc/mkinitcpio.d/*.preset` (exactly `.preset`; `.pacsave`,
`.pacnew` never match the glob) is kt-owned if **any** of:
1. first line contains `# mkinitcpio preset for kernel-test` (all current installs);
2. `ALL_config` points at `/etc/mkinitcpio.d/<same-basename>.conf` (distro
   presets point at `/etc/mkinitcpio.conf`);
3. basename matches `kt-*` or a legacy pattern (`*config*-x86_64`,
   `stable-rc-*`, `mainline-*`, `stable-*`, `localconfig`).

Rule 1 or 2 is required for removal; rule 3 alone → reported as
"looks like kernel-test, not removed" (protects against a hand-written preset).
Presets are parsed with `grep`/`sed`, **never sourced** (they run as root).

### kver resolution (suffix → `/lib/modules/<kver>`)

In order: `# Kernel version:` comment in the preset → `file -bL <vmlinuz>`
`version <kver>` → unknown (modules step skipped, warned). Verified on the
laptop: both sources agree (`7.3.9-rc1-localconfig+`).

### Classification

| Class | Condition | Counts toward KEEP | Removable |
|---|---|---|---|
| healthy | image + `/lib/modules/<kver>` present | yes | beyond KEEP only |
| half-removed | image present, modules dir gone | no | always |
| orphan | `ALL_kver` image gone | no | always |
| running | kver == `uname -r` | yes (always kept) | never |
| leftover-modules | `/lib/modules/<kver>` with no pacman owner, no `/boot/vmlinuz-*` of that kver, no preset resolving to it, not running | no | always (prune mode) |
| distro | preset/image/modules owned by pacman or preset not kt-owned | — | never |

Leftover detection needs `pacman -Qqo /lib/modules/<kver>` (checked on the
laptop: `linux73` owns `7.3.9-1-MANJARO`; the localconfig dirs are unowned).
Without `pacman` they are listed but never removed. The `file -bL` scan covers
**all** `/boot/vmlinuz-*`, so a hand-installed kernel outside kernel-test still
protects its modules dir.

### Retention (the user's requirement)

`KEEP` defaults to **5** and counts the running kernel:
keep = {running, if it is a healthy kt kernel} ∪ newest healthy kt kernels until
|keep| = KEEP. Ordering is by kernel version with `-rcN` rewritten to `~rcN`
before `sort -V`, so `7.3.7-rc1 < 7.3.7-rc2 < 7.3.7 < 7.3.10-rc1` (plain
`sort -V` puts `7.3.7` *before* its rcs — checked). Ties (same version,
different config/label) break on vmlinuz mtime. Version, not mtime, is the
primary key because `install-fast` rewrites the image mtime during bisect.

Single-target mode applies the same floor: refuse if healthy-after < KEEP
unless the target is debris. `KEEP=0` is allowed explicitly (running kernel is
still protected). On the laptop today exactly 5 healthy kt kernels exist, so a
default `make uninstall` is a no-op and `BOOT_SUFFIX=…7.3.7-rc1…` needs `KEEP=4`.

### Removal order per kernel (all via `sudo`, `rm -f` / `rm -rf --one-file-system`)

1. `dkms status -k <kver>` → `dkms remove <mod>/<ver> -k <kver>` per entry
   (the story's `dkms remove -k <kver>` without a module is invalid; failures warn
   only — dkms errors on an already-gone modules dir).
2. `/boot/{vmlinuz,initramfs,initramfs-…-fallback,System.map}-<suffix>`.
3. `/etc/mkinitcpio.d/<suffix>.{preset,conf}`.
4. `/lib/modules/<kver>` — only if no *remaining* preset resolves to the same
   kver, and the path matches `^$ROOT/lib/modules/[^/]+$` (never `rm -rf` an
   empty or computed-wrong path).

Leftover modules (prune mode only): `dkms remove` per `dkms status -k <kver>`
entry, then `rm -rf --one-file-system` with the same path guard as step 4.

Then once per run: if no kt preset remains → remove `06_kernel-test` (never
`99-sysrq.conf`); `grub-mkconfig -o /boot/grub/grub.cfg` (skipped if nothing
was removed); `grub-editenv list` → if `saved_entry` contains a removed suffix
or kver, warn and print `sudo grub-set-default …` (never change it).

### `make list-kernels`

```
KERNEL                                        KVER                     OWNER        STATE          SIZE   PLAN
kt-localconfig-stable-rc-7.3.10-rc1-x86_64 *  7.3.10-rc1-localconfig+  kernel-test  running        239M   keep
kt-localconfig-stable-rc-7.3.9-rc1-x86_64     7.3.9-rc1-localconfig+   kernel-test  healthy        239M   keep
linux73                                    >  7.3.9-1-MANJARO          linux73      distro         640M   -
(modules only)                                7.3.6-rc1-localconfig+   none         leftover-mods  227M   remove
* running   > GRUB default (saved_entry)   KEEP=5
```

- Rows: every kt preset, every distro preset, every `/boot/vmlinuz-*` without
  a preset, every `/lib/modules/<kver>` not yet shown.
- SIZE = image + initramfs(es) + modules dir (`du -sc`); footer shows reclaimable total.
- GRUB default: `grub-editenv list 2>/dev/null` (works without sudo; stderr
  carries harmless "disk does not exist" warnings on this laptop), marker only
  when `saved_entry` matches a row; otherwise footer says
  `saved_entry points at no installed kernel` — true on bb-82jq today (`7.2`).
- Plain columns via `printf '%-Ns'` (no `column` dependency); exit 0 always
  unless the discovery itself fails.

### Safety

- Plan is always printed first (KEEP / REMOVE / DEBRIS / IGNORED with reason).
- Interactive tty and not `YES=1` → `Proceed? [y/N]`; non-tty without `YES=1`
  → behaves as `DRY_RUN=1` with a hint. Avoids an accidental sudo `rm` from
  scripts.
- `x86_64`-only and sudo guard mirror `install.sh`.
- `set -euo pipefail`; `declare -A x=()`; `grep … || true` (bash-pitfall list).
- `list-kernels` never calls `sudo`; test asserts the sudo stub log is empty.

---

## Breaking changes

- [x] None — strictly additive (new target; `install.sh` only changes its
      printed hint).

---

## Rollout

- [x] `README.md` updated (targets + `KEEP`/`KVER`/`YES`)
- [x] `memory/` files updated (workflows.md vars, project.md decision row)
- [x] `docs/CAPABILITIES.md` — `cap.install.uninstall`, `cap.install.list-kernels`
- [x] `docs/stories/INDEX.md` row → `in-progress`, later `shipped`
- [x] Real-host run on bb-82jq: `make uninstall DRY_RUN=1`, then a real run with
      `KEEP=4`, then `sudo mkinitcpio -P` (done 2026-12-19, 0 errors)

---

## Testing

### CI acceptance test (`tests/ci/test-KT-005-uninstall-kernel.sh`)

Fixture builder `mk_kt_kernel <root> <suffix> <kver> [--no-image] [--no-modules]`
writes vmlinuz/initramfs/System.map/preset(with header + `# Kernel version:`)/
conf/modules dir; `mk_distro_preset` writes `linux612.preset` + a `.pacsave`.
PATH stubs: `sudo` (`exec "$@"`), `uname` (`$FAKE_UNAME_R`), `dkms`,
`grub-mkconfig`, `grub-editenv`, `file`, `pacman` (owner map from a fixture
file) — each appends argv to `$STUB_LOG`.

| # | Scenario | Assertions |
|---|---|---|
| S1 | single uninstall | 7 artefacts gone; `grub-mkconfig` once in log; `dkms remove` called with mod/ver |
| S2 | running refused | rc≠0; fixture tree byte-identical (`find | sha256sum` before/after) |
| S3 | default KEEP=5 incl. running | 8 kernels, running=7.3.2-rc1 → expected 5 remain, 3 gone |
| S3b | rc ordering | `7.3.7` final ranks above `7.3.7-rc2` |
| S4 | floor refusal | 5 healthy, single target without KEEP → rc≠0, message has `KEEP=`; nothing removed |
| S5 | debris DRY_RUN | orphan + half-removed listed; tree unchanged; with KEEP=5 and 5 healthy + 2 debris, a real run removes only the 2 debris |
| S6 | distro never touched | `linux612.preset`, `.pacsave` absent from output, still present |
| S7 | shared kver | two suffixes, same kver → remove one → modules dir still there |
| S8 | last kernel | KEEP=0, not running → `06_kernel-test` gone, `99-sysrq.conf` still present |
| S9 | post-scan clean | re-run in DRY_RUN prints no DEBRIS |
| S10 | saved_entry warn | grub-editenv stub returns a removed suffix → warning + `grub-set-default` hint, no editenv write |
| S11 | non-tty no YES | behaves as dry run |
| S12 | legacy preset name only (rule 3) | reported, not removed |
| S13 | leftover modules | unowned dir removed (+`dkms remove` logged); pacman-owned `*-MANJARO` dir kept; dir referenced by a `vmlinuz-*` without preset kept |
| S14 | no pacman | leftover listed, not removed |
| S15 | list-kernels | every fixture entry once, correct OWNER/STATE, `*` on running, `>` on saved_entry; PLAN column equals uninstall DRY_RUN plan; tree hash unchanged; sudo stub never called |

### Commands

```sh
bash tests/ci/test-KT-005-uninstall-kernel.sh
make lint                      # shellcheck, sizes, inventory
make ci-test
make verify-traceability
make dev-test
# manual, laptop:
make list-kernels
make uninstall DRY_RUN=1
make uninstall BOOT_SUFFIX=kt-localconfig-stable-rc-7.3.7-rc1-x86_64 KEEP=4
sudo mkinitcpio -P 2>&1 | grep -c '==> ERROR'   # expect 0
```

---

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (story §8) | Test pointer | Status |
|---|---|---|
| uninstall removes every artefact of one kernel | `tests/ci/test-KT-005-uninstall-kernel.sh:89` (S1) | ✅ |
| running kernel is refused | `tests/ci/test-KT-005-uninstall-kernel.sh:107` (S2) | ✅ |
| default run keeps the newest 5 including the running kernel | `tests/ci/test-KT-005-uninstall-kernel.sh:118` (S3), `:128` (S3b) | ✅ |
| single uninstall is refused below the KEEP floor | `tests/ci/test-KT-005-uninstall-kernel.sh:136` (S4) | ✅ |
| uninstall finds orphaned and half-removed installs | `tests/ci/test-KT-005-uninstall-kernel.sh:146` (S5) | ✅ |
| distro presets are never candidates | `tests/ci/test-KT-005-uninstall-kernel.sh:165` (S6) | ✅ |
| shared modules dir survives until its last preset goes | `tests/ci/test-KT-005-uninstall-kernel.sh:179` (S7) | ✅ |
| last kt kernel removes the GRUB script but keeps sysrq | `tests/ci/test-KT-005-uninstall-kernel.sh:190` (S8, S8b) | ✅ |
| leftover modules are removed | `tests/ci/test-KT-005-uninstall-kernel.sh:257` (S13), `:275` (S14) | ✅ |
| list-kernels shows every kernel without changing anything | `tests/ci/test-KT-005-uninstall-kernel.sh:284` (S15) | ✅ |
| no mkinitcpio debris afterwards | `tests/ci/test-KT-005-uninstall-kernel.sh:205` (S9); bb-82jq 2026-12-19: `make uninstall KEEP=4` removed 7.3.7-rc1 (dkms nvidia/620.85.02, 5 files, modules dir, grub-mkconfig once), then `sudo mkinitcpio -P` built all 7 presets with 0 `==> ERROR` | ✅ |

Also covered: saved_entry warning (S10 `:220`), non-tty dry run (S11 `:230`),
legacy presets (S12 `:239`), Makefile wiring. The `[y/N]` prompt was checked by
hand on a pty (`script -qec`): `n` aborts with nothing removed; `y` removes.
Read-only checks on bb-82jq: `make list-kernels` and
`make uninstall DRY_RUN=1 [KEEP=4]` give the expected plan (5 kt kernels, running
7.3.10-rc1, nothing removed at KEEP=5; 7.3.7-rc1 at KEEP=4); single-target
refusals (floor, running kernel) fire.

### Lens 2 — Capability coverage

| CAP id | Test pointer | Status |
|---|---|---|
| `cap.install.uninstall` | `tests/ci/test-KT-005-uninstall-kernel.sh` S1–S14 + `docs/CAPABILITIES.md#cap.install.uninstall` | ✅ |
| `cap.install.list-kernels` | `tests/ci/test-KT-005-uninstall-kernel.sh:284` S15 + `docs/CAPABILITIES.md#cap.install.list-kernels` | ✅ |

### Lens 3 — Self-consistency

| Check | Status |
|---|---|
| Story §7 (out-of-scope) not violated | ✅ |
| New CAPs from story §9 all appear in `docs/CAPABILITIES.md` | ✅ |
| `make verify-traceability` passes | ✅ |
| `make dev-test` passes | ✅ bb-82jq on dev @ 0043a92: 63/71 paths (88%), 496 s, SEED=140646365 (an earlier run hit the time budget at 19/71) |
| `memory/` files updated where applicable | ✅ |
