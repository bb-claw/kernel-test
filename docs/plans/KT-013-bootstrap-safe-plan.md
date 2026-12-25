# KT-013 — bootstrap-safe: plan

**Story**: [`docs/stories/KT-013-bootstrap-safe.md`](../stories/KT-013-bootstrap-safe.md)
**Branch**: `fix/KT-013-bootstrap-safe`
**Status**: shipped

## Situation

On Debian, `gcc-multilib` conflicts with every `gcc-*-linux-gnu`. Bootstrap installed the
first and then the others, so each run removed and reinstalled the cross-compilers.
Ansible runs it once per clone. The apt log of the build host shows this since August 2026.

## Problems to solve

1. **Compilers disappear during builds**, and the report blames the kernel.
2. **Root leaves files behind.** As root, bootstrap creates root-owned files in the clone.
   Ansible repairs that with its own `chown`; `sudo make bootstrap` does not.
3. **The data repo lands in `/root/git`**, because `$(HOME)` is root's home.

## Scope

- `lib/bootstrap.sh`, new `lib/bootstrap-lib.sh`
- `tests/ci/test-KT-013-bootstrap-safe.sh`, docs

## Design decisions

- **`gcc-<N>-multilib` instead of `gcc-multilib`.** The second is a wrapper around the first
  and is the only one with the conflict. The name comes from `apt-cache`, so it follows the
  release. `gcc -m32` works without the wrapper.
- **`--no-remove` on every `apt-get install`.** Whatever conflicts next, apt stops.
- **Install only what is missing.** The normal repeated run does not call apt-get at all.
- **Refuse during a build** only when packages must change, so Ansible is not blocked
  by a running test in the normal case.
- **Hand files back in an EXIT trap**, so that a failed run is covered. Only root-owned
  files are touched, and only when the clone belongs to somebody else.

## Non-goals

- Changing the Ansible role. Its `chown` steps are now redundant but harmless.

## Breaking changes

- [x] Bootstrap no longer upgrades packages that are already installed.
- [x] As root, an existing data repo is not pulled; its owner does that.

## Rollout

- [x] `README.md`, `lib/README.md`, `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #183 merged as 86f2cfb)

## Testing commands

```sh
bash tests/ci/test-KT-013-bootstrap-safe.sh
make bootstrap        # twice; the second run changes no packages
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| a repeated bootstrap changes nothing | `tests/ci/test-KT-013-bootstrap-safe.sh` "nothing missing" | ✅ |
| 32-bit support and cross-compilers live side by side | `tests/ci/test-KT-013-bootstrap-safe.sh` "gcc-multilib is never installed" | ✅ |
| no package changes during a build | `tests/ci/test-KT-013-bootstrap-safe.sh` "no package changes during a kernel build" | ✅ |
| root leaves no files behind | `tests/ci/test-KT-013-bootstrap-safe.sh` "root gives files back" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.host.bootstrap-safe` | `tests/ci/test-KT-013-bootstrap-safe.sh` + `docs/CAPABILITIES.md#cap.host.bootstrap-safe` | ✅ |

### Lens 3 — Real run in a Debian 12 container

`make bootstrap` as root in a clone of user `kt`, 2026-12-25, `debian:bookworm-slim`:

| Case | Result |
|---|---|
| fresh system | ✅ static test builds work for i386, arm64 and riscv; 0 root-owned files; data repo in the user's home |
| second run | ✅ 0 package changes |
| build running, nothing missing | ✅ runs through, 0 package changes |
| build running, `lzop` missing | ✅ stops, names `lzop`, 0 package changes, 0 root-owned files |
| `gcc-multilib` installed, cross-compilers gone | ✅ repaired |
| root-owned leftovers in `tests/` and `build/` | ✅ given back |
| `apt autoremove` afterwards | ✅ keeps the toolchain |

The first attempt also showed that `curl` was missing on a minimal system; it is now installed.

**Not run for real:** Arch, dnf and zypper installs, and the Ansible playbook.
