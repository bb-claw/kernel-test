# Code Quality

## Git Hooks (activate once with `make hooks` or `make bootstrap`)

`git config core.hooksPath .githooks` enables three hooks:

| Hook | Trigger | Checks |
|---|---|---|
| `pre-commit` | every commit | shellcheck on staged `.sh` files; executable bit on staged `tests/**/*.sh`; guard against staged `build/` `cache/` `reports/`; secret scan of the staged content |
| `commit-msg` | every commit | conventional commit format: `<type>[(<scope>)]: <desc>` |
| `pre-push` | every push | shellcheck on all tracked `.sh` files; executable bit on all `tests/**/*.sh`; test-inventory coverage; design doc on `feat/*`/`fix/*` branches; context size (CLAUDE.md ≤ 150 lines, memory/*.md ≤ 150 lines) + Claude context wiring (`lint-claude-context.sh`, KT-008); `awk` ban in VM test scripts; secret scan of every pushed commit |
| `ci-test` | `make ci-test` | `tests/ci/test-KT-011-busybox-userland.sh`: shell contract under the pinned BusyBox; bans `< /proc/self/...` in `tests/custom/*.sh` |
Skip in emergencies only: `git commit --no-verify` / `git push --no-verify`

**Secret gate (SH-075):** `scripts/secret-scan.sh` is an unchanged copy from shepherd: never edit it here. The hooks need
`gitleaks` and only warn early; the PR check decides, with script and exceptions from `dev`. A real secret: rotate it,
removing the commit is not enough. A false alarm: merge the exception first, in its own PR, as `regexes` in `.gitleaks.toml`.
That file must have `[extend]` with `useDefault = true`: without it gitleaks has no rules, and the scan refuses to run.
An exception with `paths` and `regexes` needs `condition = "AND"`; by default the path alone excuses the whole file.

---

## Commit Message Format

```
<type>[(<scope>)]: <description>
```

Types: `feat` `fix` `docs` `refactor` `chore` `ci` `test` `style` `perf`

Examples:
- `feat: add 200_my-test.sh`
- `fix(180_timer): skip sleep on i386`
- `chore(hooks): add commit-msg conventional format check`
- `docs: update branch workflow in CLAUDE.md`

---

## When Creating a Branch

1. Name: `<type>/<kebab-slug>` (e.g. `feat/200-ipc-test`, `fix/190-scheduler-i386`)
2. Create `docs/plans/<slug>-plan.md` from `docs/plans/plan-template.md` — required for `feat/*` and `fix/*` (enforced by pre-push); for story-driven work: `docs/plans/KT-NNN-<slug>-plan.md`
3. Open a PR to `main` — never commit directly to `main`
4. **Merge strategy**: always merge commits (never squash or rebase); PR title = merge commit subject; `main` has branch protection (PRs required, force-push disabled)

---

## Shell Style

- `#!/bin/bash` + `set -euo pipefail` on every lib script (`lib/`)
- `#!/bin/sh` on every test script — BusyBox sh, POSIX only
- Functions: `lowercase_snake_case` · Constants: `UPPER_SNAKE_CASE`
- Quote all expansions: `"$VAR"`, `"${VAR:-default}"`
- No `[[ ]]` in test scripts — use `[ ]` (POSIX sh)
- New fetch scripts must use the shared helpers from `lib/common.sh`:
  `setup_git_array` → `reset_to_fetch_head` → `write_kernel_version` (in that order)

---
## C Program Compilation Baseline (tests/programs/)

All programs share `tests/programs/common.mk` (included by thin per-program Makefiles). `tests/ns/Makefile` uses FLAGS_ONLY=1 to import flag variables from common.mk. **V/Q verbosity:** compiler invocations prefixed with `$(Q)` (silent at default V=0); per-binary summary lines use `@bash $(_TESTS_DIR)../lib/mklog.sh` so they carry the standard `INFO  ` timestamp format; `tests/programs/Makefile` passes `--no-print-directory --silent` to sub-makes to suppress `make[N]: Entering/Leaving` and "Nothing to be done" noise.

```
CFLAGS_COMMON   -std=c17 $(_OPT_COMMON) -D_DEFAULT_SOURCE -Wno-declaration-after-statement -Wno-implicit-function-declaration
                _LOPT_COMMON (-Wl,--gc-sections etc.) NOT in CFLAGS_COMMON — per link rule only (scan target uses clang --analyze, no link).
CFLAGS_GCC      -Wall -Wextra -Wpedantic -Werror -Wformat=2 -Wshadow -Wwrite-strings -Wstrict-prototypes -Wold-style-definition -Wredundant-decls -Wnested-externs -Wmissing-include-dirs -Wjump-misses-init -Wlogical-op
CFLAGS_CLANG    -Weverything -Werror -Wno-unknown-warning-option -Wno-disabled-macro-expansion -Wno-unsafe-buffer-usage
```
OPTIMIZATION: `speed` (-O2+gc-sections) | `size` (-Os+gc-sections) | `ultra` (-Oz+LTO+gc-sections) | `debug` (-Og -g) | `none` (-O0) | `valgrind` (-O0 -g -fanalyzer, glibc/static). `valgrind-build` = build only; `valgrind` in ns/ = build + run all subcommands (EPERM→skip, exit 99→fail).
- **serial-capture (HOST_ONLY=1)**: `bin/serial-capture-gcc` (musl-gcc, quality gate) + `bin/serial-capture` (musl-clang, shipped). termios rules out nolibc.
- **cross-compiled programs**: `bin/<arch>/<name>` (GCC shipped) + `bin/x86_64/<name>-clang` (musl-clang quality gate). Per-program extras: `CFLAGS_CLANG_EXTRA`, `CFLAGS_arm64_EXTRA`, `CFLAGS_riscv_EXTRA`.
- **arena-test x86_64**: plain `gcc` + kernel nolibc (`-isystem KERNEL_TREE/tools/include/nolibc -include nolibc.h -nostdlib`); eliminates musl-gcc dep for this binary. Other arches keep glibc cross-compilers.
- **nolibc not viable for**: perf-event (`SYS_perf_event_open` absent), snapshot (klog/pwd), syscall-tests (socket/eventfd/shm), serial-capture (termios), ns/ (ipc/sem).
- **musl hard-required** for quality gates: `make bootstrap` installs `musl` (Arch) / `musl-tools` (Debian). Clang suppressions: `-Wno-disabled-macro-expansion` (musl stderr macro); `-Wno-unsafe-buffer-usage` (bounds-correct pointer arithmetic). Valgrind builds: `bin/x86_64/<name>-valgrind` (gcc/glibc, x86_64-only; `make valgrind-build`). Suppressions: `tests/programs/valgrind.supp`. `make valgrind` in `tests/ns/` builds + runs all ns-* subcommands; EPERM exits are skip (exit ≠ 99), exit 99 = valgrind memory error = fail.
- **`clock_gettime()` inside a time namespace on riscv TCG** → on QEMU 11.x riscv TCG the vDSO seqlock for the per-namespace vvar page is not made coherent after a `timens_offsets` write; the child's vDSO spin reads an odd seq value forever, hanging the VM at 99% CPU. Fix: use `syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &ts)` to bypass the vDSO and go directly to the kernel, which applies the timens offset correctly. Confirmed regression QEMU 10.x (passes) vs 11.x (hangs). See `fix/ns-time-riscv-vdso-hang`.
---
## Bash Lib Script Pitfalls

- **`${arr[-1]:-}` on empty array with `set -euo pipefail`** → bash evaluates the subscript before applying `:-`; prints `arr: bad array subscript` and `set -e` aborts the script. Triggered when `mapfile -t arr < <(...)` receives no output (e.g. `ls-remote` fails on transient TLS error). Fix: `[[ ${#arr[@]} -gt 0 ]] && VAR=${arr[-1]} || VAR=""`.
- **`printf` with format string starting with `-`** → bash's `printf` builtin tries to parse it as an option; produces `printf: - : invalid option`. Fix: `printf -- '- [ ] ...' args`. Affects any shell lib script (`lib/`, `scripts/`) where the format string is a literal dash-prefixed string (e.g., Markdown list items).
- **`declare -A arr` without `=()` on bash 5.1 with `set -u`** → `${#arr[@]}` on a declared-but-never-assigned associative array triggers `arr: unbound variable` on bash 5.1.16 (ubuntu-22.04 CI); bash 5.3 silently returns 0. Fix: always use `declare -A arr=()` for explicit empty initialization in lib scripts.
- **`var=$(grep ... | cut ...)` with `set -o pipefail` aborts when grep finds nothing** → with `pipefail`, a grep exit code of 1 (no match) or 2 (file not found) propagates through the pipeline; `set -e` aborts the script. Silent in production (file always present) but fatal in standalone / CI invocations. Fix: `var=$(grep ... | cut ... || true)`.

---

## initramfs Construction Requirements (lib/initramfs.sh)

- **`/etc/passwd` + `/etc/group`**: let the shell and tools resolve uid/gid 0.
- **`dmesg -n 1` at top of `/init`**: Deferred kernel printk messages (mmc probe errors, driver register dumps) are flushed asynchronously to the serial console and can split a `< TEST PASS:` marker mid-write, breaking `parse_serial_output`'s `grep -c '^< TEST PASS:'` anchor (observed: 42/43 instead of 43/43 on VF2). The kernel checks `console_loglevel` at flush time, so setting it to `KERN_EMERG` (1) before any test output prevents all such interleaving. The ring buffer is unaffected — `dmesg` in test scripts still reads all messages.

- **Protocol markers go to `/dev/console`**: no userspace buffer can reorder them or lose `TEST_DONE` before `reboot -f`.
- **BusyBox is fetched on demand** and checked against `lib/busybox-pins.sh` on every initramfs build; a damaged or outdated cached binary is replaced.

---

## VM Test Scripts (BusyBox sh)

The Toybox workarounds (no `elif`, no `$!`, no `command -v`, no `awk`, …) are history since KT-011: `test-KT-011-busybox-userland.sh` runs each of those constructs under the pinned BusyBox. Some older tests still avoid them; that is harmless.

- **`cmd < /proc/self/FILE`** → the shell opens the file in the forked child, then replaces that child with `cmd`; `maps` then reads as empty. Use `/proc/$$/FILE`, or let `cmd` open `/proc/self/FILE` itself. **Enforced by `test-KT-011-busybox-userland.sh`.**
- **Shell builtins do not fork** (`true`, `echo`, `printf`, `kill`, `test`): a fork/exec test needs `/bin/true`.
- **i386 `sleep`** → musl uses the 32-bit `nanosleep`; with `CONFIG_COMPAT_32BIT_TIME=n` the BusyBox applet returns 0 at once. `lib/initramfs.sh` replaces it with `syscall-tests sleep` (`clock_nanosleep_time64`), which fails if the helper is missing. `usleep` and `timeout` still have the problem: do not use them.
- **FIFO open with `&`** → writer and reader both block in `open()`; if the background job is not scheduled first, both hang until the VM timeout. Open with `exec 3<>"$FIFO"`, or test only the inode.

---

## Test Script Pattern

```sh
#!/bin/sh
fails=0
ok()   { printf 'ok: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; fails=$((fails + 1)); }
skip() { printf 'skip: %s\n' "$*"; }

[ -r /some/file ] || { skip "prerequisite absent"; exit 0; }
if [ condition ]; then ok "thing works"; else fail "thing broken"; fi
[ $fails -eq 0 ] || exit 1
```

---
## Memory File Update Triggers

| When you… | Update |
|---|---|
| Add a test script | `test-inventory.md` (new row, update next slot) · `project.md` |
| Remove a test script | `test-inventory.md` (remove row) · `project.md` |
| Add/remove a config profile | `config-profiles.md` · `project.md` |
| Change a Makefile variable (name, default, purpose) | `workflows.md` |
| Change build, fetch, or test pipeline behaviour | `workflows.md` · `project.md` |
| Discover a new VM shell pitfall | `code-quality.md` (VM Test Scripts) + a case in `test-KT-011-busybox-userland.sh` |
| Change a git hook or quality gate | `code-quality.md` (hooks table) |

## Review Checklist (before opening a PR)
- [ ] `make dev-test` passes (>70% decision paths, ≤6 min)
- [ ] `shellcheck --severity=warning` clean (pre-push does this automatically)
- [ ] All test scripts are executable (`ls -la tests/custom/`)
- [ ] `make all NO_FETCH=1 CONFIGS=tinyconfig ARCHS="x86_64 i386"` passes
- [ ] New test: skip guard present for missing kernel options
- [ ] All error paths in lib scripts write `STATUS=FAIL` before `die`
- [ ] Memory files updated (`memory/test-inventory.md`, `memory/code-quality.md`)
- [ ] Design doc (`docs/plans/<slug>-plan.md`) complete; Shipping evidence table filled; `make verify-traceability` passes if CAP ids added
- [ ] README.md updated if new `make` targets, variables, or user-visible behaviors were added
