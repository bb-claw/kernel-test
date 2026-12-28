# KT-019 — patch-rc-check: plan

**Story**: [`docs/stories/KT-019-patch-rc-check.md`](../stories/KT-019-patch-rc-check.md)
**Branch**: `feat/KT-019-patch-rc-check`
**Status**: shipped

## Situation

Checked on 2026-12-28:

- Own patches were tested on v7.4-rc7, v7.4 and mainline, not on stable-rc.
- `make verify-patch` only builds single files. Nothing boots a patched stable-rc or keeps results per rc.
- The newest stable series with an rc branch is 7.3.y (7.3.11-rc1). There is no `linux-7.4.y` branch yet.
- A stable-rc branch keeps its rc until the next one is pushed: 7.3.11-rc1 was still there five days
  after 7.3.11 was released. So a check can be late.

| Own patch | Bug in 7.3.11-rc1? | Applies? | First possible good rc |
|---|---|---|---|
| `vdso-memcpy-os` | yes, from the source | yes | 7.3.11-rc1 |
| `phy-cadence-regmap` | yes, from the source | yes | 7.3.11-rc1 |
| `sv57` | no, the option came with 7.4 | no | first 7.4.y rc |
| `riscv-cfi-ld` | yes, reproduced with GNU ld 2.44 | yes, but not to mainline | 7.3.11-rc1 |
| `modpost-pci-alias` | yes, reproduced with a test module | yes | 7.3.11-rc1 |
| `cgroup-proc-fs` (no mail planned) | yes, from the source | yes | only if it is to be sent |

"From the source" means read, not yet reproduced. "Reproduced" means the build test only, not a boot.

The landlock patch from August is not needed any more: another fix (`c4e941bb7654`) is upstream, and 7.3.11-rc1
builds without the error.

## Decisions by the maintainer (2026-12-28)

| Question | Decision |
|---|---|
| "Current and next 2" | Three different stable-rc releases over time |
| Series without the bug | Do not count |
| Which mails wait | Own patches only |
| Evidence per rc | Reproducer without and with the patch, plus the VM tests |
| Who starts it | The maintainer, one command on the laptop |
| Patch changed or rc failed | Nothing resets |
| Storage | Data repo, plus a table for the mail; public results of unsent patches are fine |
| Older signed patches | Added if still valid: `riscv-cfi-ld` and `modpost-pci-alias` |
| Enforcement | The command only informs; the AI assistant reminds "not ready, needs x more good rcs" |

## Design decisions

- **A patch takes part when `.work/<topic>/rc-check.conf` exists.** It names the branch, the number of
  commits, the reproducer, and profile and architectures for the VM tests. It is parsed, not sourced.
- **One reproducer script per patch**, `.work/<topic>/rc-repro.sh SRC OUT`. Its last line is `BUG: yes`
  or `BUG: no`; anything else means "not tested". Exit codes are not used, because a failing `make`
  or QEMU would look like the bug. It works for build bugs and boot bugs.
- **Newest stable series only**, taken from the branch list of the stable-rc repository; `SERIES=7.3`
  selects another one. The version comes from the kernel `Makefile`, as in the rest of the harness.
- **One good rc per version** (7.3.12-rc1 and -rc2 count once), as they are nearly the same code.
- **Own kernel tree** in `~/.cache/kernel-test-patch-rc/`: a shallow clone with one clean and one patched
  worktree. Own build directory and own ccache. No other tree is used or changed.
- **The VM tests call `lib/build.sh`, `lib/initramfs.sh` and `lib/vm.sh` directly.** `make all` always
  builds in `build/` and commits a report, which would mix patched kernels into the release results.
- **Unpatched VM tests run only after a failure**, to tell a broken rc from a broken patch.
- **The version of the patch is stored with each result** (`git patch-id --stable`). A new changelog or
  sign-off does not change it. Nothing resets, but the status and the mail table say when a result
  belongs to older code. Otherwise the mail would claim tests that this code never had.
- **Results**: `DATA_REPO/patches/<topic>/<rc>/` with `result.txt` and logs, committed but not pushed, like
  reports. The table goes to `.work/<topic>/rc-results.txt`, a file of its own, so that no text written
  by the user is changed.
- **Order of work**: the reproducers run one after another, each with all cores; VM tests as in the harness.

Rejected: extending `make verify-patch` (other purpose, compares two git refs, no boot), and a git hook
that stops sending (the maintainer wants information only).

## Scope

- `scripts/patch-rc.sh` (new): fetch, check, store, status
- `Makefile`: `patch-rc`, `patch-rc-status`, variables `TOPIC`, `SERIES`, `PATCH_DIR`
- `tests/ci/test-KT-019-patch-rc-check.sh` (new), with a small fake kernel repository, no real build
- `memory/patch-workflow.md`: the rule, and "run `make patch-rc-status` before preparing a mail"
- Outside this repo: `rc-check.conf` and `rc-repro.sh` for `vdso-memcpy-os`, `phy-cadence-regmap`,
  `riscv-cfi-ld`, `modpost-pci-alias` and `sv57`; the `kernel-patch` skill (create both files, remind about missing rcs, put the table into the draft)

No changes to: `verify-patch`, `make all`, reports, presets, the other clones.

## Steps

1. Script with status and counting, and the CI test for every scenario.
2. Fetch, worktrees, reproducer, VM tests, storage.
3. Reproducers for the five patches. Each must show the bug on v7.4 first, otherwise it is wrong.
   `riscv-cfi-ld` needs GNU ld 2.44, built from source. Its rebase to mainline is the maintainer's decision:
   the rebased patch does not apply to 7.3.y, and the current one not to 7.4.y.
4. First real run on 7.3.11-rc1, if it is still on the branch, otherwise on the next rc.
5. Skill, docs, shipping evidence.

## Risks

- **The data repo is public on GitHub.** After a push, topic names, results and logs of unsent patches are
  visible. The patch and the mail text are never stored there. `PRIVATE=1` in `rc-check.conf` keeps a topic
  only in `.work`, for example for a security bug.
- **Waiting has a price.** Someone else may send the same fix first. Search the lists again before sending.
- **New patches go to mainline first.** Good stable-rc results do not replace a test on current mainline.
- **Few affected series.** SV57 stays at 0 until 7.4.y has rcs.
- Disk: one more kernel tree and builds. `~` had 329 GB free on 2026-12-28.

## Breaking changes

- [x] None, new targets only.

## Rollout

- [x] `README.md`, `CLAUDE.md`, `memory/workflows.md`, `memory/patch-workflow.md`, `CHANGELOG.md` updated
- [x] `docs/CAPABILITIES.md` updated with `cap.patch.rc-check`
- [x] `docs/stories/INDEX.md` row updated to `shipped`

## Testing commands

```sh
bash tests/ci/test-KT-019-patch-rc-check.sh
make patch-rc TOPIC=vdso-memcpy-os && make patch-rc-status
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| a good rc is counted | `tests/ci/test-KT-019-patch-rc-check.sh` "good-rc-is-counted", "unchanged-rc-is-not-repeated" | ✅ |
| ready after three good rcs | `tests/ci/test-KT-019-patch-rc-check.sh` "ready-after-three" | ✅ |
| an rc without the bug does not count | `tests/ci/test-KT-019-patch-rc-check.sh` "not-affected", "needs-backport" | ✅ |
| a broken test is not a result | `tests/ci/test-KT-019-patch-rc-check.sh` "broken-reproducer", "broken-vm-harness", "broken-rc", "broken-setup-keeps-a-real-result" | ✅ |
| nothing resets the count | `tests/ci/test-KT-019-patch-rc-check.sh` "nothing-resets" | ✅ |
| results are kept and ready for the mail | `tests/ci/test-KT-019-patch-rc-check.sh` "results-kept", "private-topic", "foreign-staged-files" | ✅ |
| other test results stay untouched | `tests/ci/test-KT-019-patch-rc-check.sh` "isolated" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.patch.rc-check` | `tests/ci/test-KT-019-patch-rc-check.sh` + `docs/CAPABILITIES.md#cap.patch.rc-check` | ✅ |

### Lens 3 — Real run

| Check | Status |
|---|---|
| Each reproducer shows the bug on v7.4 | ✅ 2026-12-28, 5 of 5 |
| No bug on v7.4 with the patch | ✅ 4 of 5; `riscv-cfi-ld` does not apply to v7.4 and needs a rebase |
| `make patch-rc` on 7.3.11-rc1, 26 minutes with an empty cache | ✅ 4 patches good (VM tests 52/52), `sv57` not affected |
| `~/git/linux`, `linux-dev`, `linux-stable-rc` unchanged after the run | ✅ |

The VM tests run on `defconfig`. They look for side effects; the reproducer shows the fix itself.
