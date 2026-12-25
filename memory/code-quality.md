# Code Quality

## Git Hooks (activate once with `make hooks` or `make bootstrap`)

`git config core.hooksPath .githooks` enables three hooks:

| Hook | Trigger | Checks |
|---|---|---|
| `pre-commit` | every commit | shellcheck on staged `.sh` files; executable bit on staged `tests/**/*.sh`; guard against staged `build/` `cache/` `reports/` |
| `commit-msg` | every commit | conventional commit format: `<type>[(<scope>)]: <desc>` |
| `pre-push` | every push | shellcheck on all tracked `.sh` files; executable bit on all `tests/**/*.sh`; test-inventory coverage; design doc on `feat/*`/`fix/*` branches; context size (CLAUDE.md ≤ 150 lines, memory/*.md ≤ 150 lines) + Claude context wiring (`lint-claude-context.sh`, KT-008); `awk` ban in VM test scripts |
| `ci-test` | `make ci-test` | `tests/ci/test-toybox-pitfalls.sh`: static grep bans `elif`, `$_varname`, bare `sh -c` in all `tests/custom/*.sh` and `tests/001_smoke.sh` |
Skip in emergencies only: `git commit --no-verify` / `git push --no-verify`

---

## Commit Message Format

```
<type>[(<scope>)]: <description>
```

Types: `feat` `fix` `docs` `refactor` `chore` `ci` `test` `style` `perf`

Examples:
- `feat: add 200_my-test.sh`
- `fix(180_timer): skip sleep on Toybox i686`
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
- `#!/bin/sh` on every test script — Toybox sh 0.8.9 (POSIX only)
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

- **`/etc/passwd` + `/etc/group` required on SMP hardware**: Toybox sh calls `getpwuid(0)` in `setup_env()` to populate HOME/USER/SHELL. Without `/etc/passwd` it falls back to a BSS struct; on multi-core RISC-V (VisionFive 2 / JH7110) concurrent subprocesses alias into the same NOFORK TT-union BSS region causing SIGSEGV in ~7 of 43 test scripts. Fix: `printf 'root:x:0:0:root:/root:/bin/sh\n' > "$STAGE/etc/passwd"` and matching `/etc/group` — already in initramfs.sh; do not remove.
- **`dmesg -n 1` at top of `/init`**: Deferred kernel printk messages (mmc probe errors, driver register dumps) are flushed asynchronously to the serial console and can split a `< TEST PASS:` marker mid-write, breaking `parse_serial_output`'s `grep -c '^< TEST PASS:'` anchor (observed: 42/43 instead of 43/43 on VF2). The kernel checks `console_loglevel` at flush time, so setting it to `KERN_EMERG` (1) before any test output prevents all such interleaving. The ring buffer is unaffected — `dmesg` in test scripts still reads all messages.

## Toybox sh 0.8.11+ Breaking Changes (affects all versions ≥ 0.8.11)

- **`sh` is a NOFORK builtin** — `sh script.sh` (bare name) runs the script recursively in the same process via "command recursion", bypassing fork+exec. The inner invocation uses a different output path that does not flush to the serial console. **Fix: always use `/bin/sh script.sh` (full path) in `/init` and in any test that forks a shell subprocess.** `/bin/sh` has a `/` in the path, which forces fork+exec and bypasses the NOFORK optimization.
- **Block-buffered stdout** — default stdout buffer type switched from line-buffered to block-buffered. `printf` output may be lost on process exit if the buffer is not flushed. For child processes (test scripts via `/bin/sh "$t"`), this resolves naturally: fork+exec creates a separate process that flushes stdio on normal exit. For the `/init` process itself, `reboot -f` is a direct syscall that never returns, so atexit flush never happens — any buffered `echo` output (including `TEST_DONE`) is silently dropped. Additionally, buffered parent-echo output bursts onto the UART when the 8 KB buffer fills, appearing out-of-order relative to child test output. **Fix: write all protocol markers in `/init` directly to `/dev/console` (`printf 'MARKER\n' > /dev/console`), bypassing the block buffer.** The `/dev/console` redirect opens the device, does a single write() syscall, and closes — immediate and ordered. Applied to: `BOOT_OK`, `> TEST RUN:`, `< TEST PASS:`, `< TEST FAIL:`, summary line, and `TEST_DONE` in `lib/initramfs.sh`.

---

## Toybox sh 0.8.9 Pitfalls (test scripts)
- **`trap`** → not a builtin; use `/bin/kill` for cleanup **`kill` builtin** → only `kill -0 $$` works; use `/bin/kill` for all other signals
- **`sleep N` on i386** → Toybox i686 sleep exits non-zero; guard with `if sleep N; then ... else skip ...; fi`
- **`$(( ))` in while loops** → OOM in 512 MB VM; use `for i in 1 2 3 ... 20` instead
- **`$!`** → always empty (0.8.14); `kill "$!"` signals nothing and the test can still pass. Let the child publish its PID: `/bin/sh -c 'echo $$ > "$F"; exec sleep 60' &`. **Enforced by `test-toybox-pitfalls.sh`.** `wait PID` is unreliable too (may return 0 for a signalled child, or hang): have a wrapper shell write `$?` to a file and poll it.
- **`if ! func`** → `!` is ignored for shell functions (external commands and `[` are fine). Use `if func; then :; else ...; fi`. **Enforced by `test-toybox-pitfalls.sh`.**
- **`command -v X`** → no `command` builtin in 0.8.14, always fails; `030_check-dmesg` skipped itself for months this way. **Enforced by `test-toybox-pitfalls.sh`.** Also: `printf "$BIG" | grep` deadlocks above 64 KB (KT-001; 0.8.14 as well) — grep a file.
- **busyloops** (`while :; do :; done`, `while true; ...`) → leak memory until the guest OOMs; use `exec sleep N` as a background target. Earlier notes blaming arm64 TCG `fork()`/`sleep` for this were caused by the empty `$!`.
- **`elif`** → Toybox sh 0.8.9 bug: when `if...elif...else...fi` is used and `if` is true, both the `if` body and the `else` body execute. Fix: nested `if/else/fi`. **Enforced by `test-toybox-pitfalls.sh`.**
- **`$_varname` leading underscore** → Toybox sh parses `$_name` as `$_` (last-arg special var) + literal `name`. Rename to a plain name (`src` not `_src`). **Enforced by `test-toybox-pitfalls.sh`.**
- **bare `sh -c`** → NOFORK in Toybox 0.8.11+: runs via longjmp, no fork/exec. Applies to `unshare`/`nsenter` args too. Always use `/bin/sh -c` (path forces fork+exec). **Enforced by `test-toybox-pitfalls.sh`.**
- **`dd if=FILE bs=N count=N`** → Toybox dd ignores key=value args; use `head -c N` instead
- **`awk`** → not compiled into the prebuilt Toybox 0.8.9 binary; use `grep | cut -f2` for tab-delimited `/proc` files, or `cut -d: -f2` for colon-delimited. Caught by pre-push hook (check 6).
- **`if out=$(cmd); then`** or **`out=$(cmd) || fallback`** → Toybox sh bug: variable assignment always exits 0; command's real exit code is swallowed; `if` branch always evaluates true, `||` branch never fires. Fix: `cmd > /tmp/out.txt 2>/dev/null`; test file with `[ -s /tmp/out.txt ]`; read for diagnostics. Detected by `test-static-analysis.sh` check 1.
- **`tr`** → not compiled into the prebuilt Toybox 0.8.9 binary; use `sed 's/old/new/g'` for character substitution or `grep -o` for character filtering.
- **Multi-line string comparison in `[ ]`** → Toybox sh 0.8.9 bug: `[ "$var" = "line1\nline2" ]` returns false even when `$var` is exactly that content. Fix: use `grep -q "^pattern$" file` or compare individual lines instead of comparing a multi-line captured variable against a literal multi-line string.
- **FIFO blocking open with `&`** → `printf 'x' > "$FIFO" &` + `cat "$FIFO"`: both the background writer and the reader block in `open()` waiting for the other end; if the background fork is not scheduled before the reader, both deadlock until VM timeout. Fix: open with `exec 3<>"$FIFO"` (O_RDWR, non-blocking) and close immediately, or use only inode-level tests (mkfifo + `-p`). Do not attempt write+read on the same fd — Toybox sh 0.8.9's `read` builtin ignores `<&N` redirects when reading from a pipe fd, always returning empty.
- **`case "$val" in N*)` numeric glob on arm64/riscv** → pattern like `1*|2*|3*` fails to match numeric strings (e.g. `3884`) on arm64/riscv Toybox sh. Fix: use `[ "$val" -gt 0 ] 2>/dev/null` for positive-integer checks instead of glob patterns.
- **`cmd | grep -q 'pat' \<newline>    && ok || fail`** → Toybox sh bug: `\<newline>` (line continuation) at the end of a command inside a pipeline passes trailing whitespace (the indentation of the next line) as an extra file argument to the last command before the `\`. `grep` receives a space as a filename and exits non-zero, triggering `|| fail` even when the pipeline input matches. Fix: use `if cmd | grep -q 'pat'; then ok; else fail; fi` — avoid `\<newline>` inside pipeline + `&&`/`||` chains entirely.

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
| Discover a new Toybox sh bug | `code-quality.md` (Toybox pitfalls list) |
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
