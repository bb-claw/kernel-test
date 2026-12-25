# toybox-background-pid: plan

**Branch**: `fix/toybox-background-pid`
**Status**: in-progress

## Situation

Five VM tests relied on shell features that Toybox 0.8.14 `sh` does not have. They
failed silently, so the tests reported success without testing anything.

## Problems to solve

1. **`$!` is always empty.** `160_signal` never sent a signal: `kill ''` failed and the
   follow-up `kill -0 ''` was read as "process is dead", so it printed `ok`. Its busyloop
   then leaked memory until the OOM killer ended it, three times per run. On the EPYC host
   that took i386 VMs to 372 s on average and 1064 s at most (timeout 1080 s), which showed up as
   an intermittent "i386 hang". `360_ns-setns` always skipped its cross-namespace check and
   `130_fork-exec` never checked the child's exit status.
2. **There is no `command` builtin.** `030_check-dmesg` and `090_check-clocksource` start
   with `command -v dmesg`, so they skipped themselves in every 0.8.14 run (about 10 000 VMs
   since July). Boot-time problems were only visible through `480_snapshot`.
3. **`printf "$KLOG" | grep` deadlocks above 64 KB**, on 0.8.14 too. This is the KT-001 hang:
   0.8.15 was the first version that got past the `command -v` guard.

## Design decisions

- **The child publishes its own PID** with `echo $$ > file`, then `exec sleep`. No busyloop,
  so no memory leak, and arm64/riscv no longer need to skip.
- **A wrapper shell records the exit status in a file.** `wait PID` is unreliable in Toybox.
  The status (128 + signal) proves which signal killed the process.
- **Setup errors are failures, not skips**, so a broken test cannot look green again.
- **`030_check-dmesg` greps a file** and recognises the riscv form `Oops [#1]`.
- **CI bans** `$!`, `! function` (Toybox ignores the `!`) and `command -v` in VM tests.

## Non-goals

- Moving to Toybox 0.8.15. The KT-001 blocker is gone, but that needs its own test run.
- Failing on kernel WARNINGs. `030_check-dmesg` reports them as `info`, as designed.

## Breaking changes

- [x] None for users. `030` and `090` can now report real problems they used to miss.

## Testing commands

```sh
bash tests/ci/test-toybox-pitfalls.sh
make all NO_FETCH=1
```
