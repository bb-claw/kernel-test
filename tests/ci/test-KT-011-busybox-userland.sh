#!/bin/bash
# KT-011 — the test VMs run on a pinned BusyBox with a shell that works.
#
# CAPs: cap.vm-tests.busybox-userland
#
# Download and initramfs logic run against a fake registry (file://) with fake
# pins, so no network is needed. The shell contract runs the real pinned binary
# when cache/busybox-x86_64 is present (CI downloads it first).
# shellcheck disable=SC2016  # literal shell snippets are passed to BusyBox
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
# shellcheck source=lib/busybox-pins.sh
. "$REPO/lib/busybox-pins.sh"
tmpdir; WORK="$_LAST_TMPDIR"
ARCHES=(x86_64 i386 arm64 riscv)

# ── Pins ─────────────────────────────────────────────────────────────────────
begin_test "every architecture has its own pinned checksums"
all=''
for a in "${ARCHES[@]}"; do
    pin=$(busybox_pin "$a")
    if [[ $pin =~ ^[0-9a-f]{64}\ [0-9a-f]{64}$ ]]; then pass "$a pinned"; else fail "$a: malformed pin '$pin'"; fi
    all+="${pin/ /$'\n'}"$'\n'
done
assert_eq "$(printf '%s' "$all" | sort -u | wc -l)" 8 "no checksum used twice"
assert_exit1 "unknown arch rejected" busybox_pin sparc

# ── Download, with a fake registry and matching fake pins ────────────────────
FAKE="$WORK/repo"
mkdir -p "$FAKE/lib" "$FAKE/tests/custom" "$WORK/reg/blobs" "$WORK/img/bin"
cp "$REPO"/lib/{common,download-busybox,initramfs}.sh "$FAKE/lib/"
printf '#!/bin/sh\necho fake busybox\n' > "$WORK/img/bin/["
chmod +x "$WORK/img/bin/["
# Like the real image: commands are hard links, and busybox is not the first.
for c in busybox sh sleep ls; do ln "$WORK/img/bin/[" "$WORK/img/bin/$c"; done
tar -C "$WORK/img" --sort=name -czf "$WORK/layer.tgz" bin
LAYER=$(sha256sum < "$WORK/layer.tgz" | cut -c1-64)
BIN=$(sha256sum < "$WORK/img/bin/busybox" | cut -c1-64)
cp "$WORK/layer.tgz" "$WORK/reg/blobs/sha256:$LAYER"
sed "s/^\( *[a-z0-9_]*) *printf '%s %s' \)[0-9a-f]* .*/\1$LAYER \\\\/; s/^ *[0-9a-f]\{64\} ;;/        $BIN ;;/" \
    "$REPO/lib/busybox-pins.sh" > "$FAKE/lib/busybox-pins.sh"
assert_eq "$(bash -c ". '$FAKE/lib/busybox-pins.sh'; busybox_pin i386")" "$LAYER $BIN" "fake pins in place"

# dl REGISTRY ARCH... — sets OUT and RC.
dl() {
    local reg="$1"; shift
    RC=0
    OUT=$(cd "$FAKE" && CACHE_DIR=cache BUSYBOX_AUTH_URL='' BUSYBOX_REGISTRY="$reg" \
        lib/download-busybox.sh "$@" 2>&1) || RC=$?
}
GOOD="file://$WORK/reg" NONE="file://$WORK/nowhere"

begin_test "download installs a verified binary and its command list"
dl "$GOOD" x86_64 arm64
assert_eq "$RC" 0 "exit 0"
assert_eq "$("$FAKE/cache/busybox-arm64")" "fake busybox" "binary complete and executable"
assert_eq "$(tr '\n' ' ' < "$FAKE/cache/busybox-arm64.applets")" "[ ls sh sleep " "command list without busybox itself"

begin_test "a cached binary needs no network"
dl "$NONE" x86_64
assert_eq "$RC" 0 "exit 0 without a registry"
assert_contains "$OUT" "already cached" "says so"

begin_test "a damaged cached binary is replaced"
echo damage >> "$FAKE/cache/busybox-x86_64"
dl "$GOOD" x86_64
assert_eq "$RC" 0 "exit 0"
assert_eq "$(sha256sum < "$FAKE/cache/busybox-x86_64" | cut -c1-64)" "$BIN" "pinned binary restored"

begin_test "a wrong archive is refused"
echo tampered > "$WORK/reg/blobs/sha256:$LAYER"
rm -f "$FAKE"/cache/busybox-i386*
dl "$GOOD" i386
assert_eq "$RC" 1 "exit 1"
assert_contains "$OUT" "Checksum mismatch" "names the reason"
if [[ -e $FAKE/cache/busybox-i386 ]]; then fail "tampered file installed"; else pass "nothing installed"; fi
cp "$WORK/layer.tgz" "$WORK/reg/blobs/sha256:$LAYER"

begin_test "no network and no cache is a clear error"
dl "$NONE" i386
assert_eq "$RC" 1 "exit 1"
assert_contains "$OUT" "Download failed" "names the reason"

# ── Initramfs ────────────────────────────────────────────────────────────────
begin_test "initramfs fetches a missing BusyBox by itself, also in parallel"
if ! command -v cpio > /dev/null; then
    printf '  skip  cpio not installed\n'
else
    rm -rf "$FAKE/cache"
    # irfs CONFIG ARCH
    irfs() {
        (cd "$FAKE" && BUILD_DIR=build CACHE_DIR=cache BUSYBOX_AUTH_URL='' BUSYBOX_REGISTRY="$GOOD" \
            lib/initramfs.sh "$1" "$2") > "$WORK/irfs-$1-$2.log" 2>&1
    }
    pids=(); rc=0
    for c in a b c; do irfs "$c" i386 & pids+=("$!"); done
    irfs a x86_64 & pids+=("$!")
    for p in "${pids[@]}"; do wait "$p" || rc=1; done
    assert_eq "$rc" 0 "four parallel builds succeed"
    assert_eq "$(cat "$WORK"/irfs-*-i386.log | grep -c 'Downloading busybox-i386')" 1 "downloaded once"
    assert_eq "$(readlink "$FAKE/build/initramfs-a-x86_64/bin/sh")" busybox "commands link to busybox"
    assert_eq "$(readlink "$FAKE/build/initramfs-a-x86_64/bin/sleep")" busybox "x86_64 uses the BusyBox sleep"
    begin_test "i386 gets a sleep that really sleeps"
    s="$FAKE/build/initramfs-a-i386/bin/sleep"
    if [[ -L $s ]]; then fail "i386 sleep is still the BusyBox applet"; else pass "applet replaced"; fi
    assert_contains "$(cat "$s")" "syscall-tests sleep" "uses the helper"
    if [[ -x /usr/bin/syscall-tests ]]; then
        printf '  skip  /usr/bin/syscall-tests exists on this host\n'
    else
        assert_exit1 "fails when the helper is missing, so tests skip" /bin/sh "$s" 0
    fi
fi

# ── sleep helper: uses the 64-bit syscall, falls back, reports errors ────────
begin_test "sleep helper"
if ! command -v gcc > /dev/null; then
    printf '  skip  gcc not installed\n'
else
    cat > "$WORK/fake.c" <<'C'
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
long __wrap_syscall(long nr, ...);
int __wrap_nanosleep(const struct timespec *a, struct timespec *b);
long __wrap_syscall(long nr, ...)
{
	va_list ap;
	va_start(ap, nr);
	(void)va_arg(ap, int);
	(void)va_arg(ap, int);
	long long *ts = va_arg(ap, long long *);
	va_end(ap);
	errno = atoi(getenv("ERR64"));
	if (errno)
		return -1;
	printf("time64 %lld.%09lld\n", ts[0], ts[1]);
	return 0;
}
int __wrap_nanosleep(const struct timespec *a, struct timespec *b)
{
	(void)b;
	printf("nanosleep %ld.%09ld\n", (long)a->tv_sec, a->tv_nsec);
	return 0;
}
C
    gcc -O1 -w -pthread -USYS_clock_nanosleep_time64 -DSYS_clock_nanosleep_time64=99407 -o "$WORK/slp" \
        "$REPO/tests/programs/syscall-tests/syscall-tests.c" "$WORK/fake.c" -Wl,--wrap=syscall,--wrap=nanosleep
    assert_eq "$(ERR64=0 "$WORK/slp" sleep 1.5)" "time64 1.500000000" "uses clock_nanosleep_time64"
    assert_eq "$(ERR64=38 "$WORK/slp" sleep 2)" "nanosleep 2.000000000" "falls back on ENOSYS"
    assert_exit1 "other errors are reported" env ERR64=22 "$WORK/slp" sleep 1
    assert_exit1 "invalid time rejected" env ERR64=0 "$WORK/slp" sleep 1x
fi

# ── Shell contract: what VM tests may rely on ────────────────────────────────
BB="$REPO/cache/busybox-x86_64"
begin_test "shell contract (pinned BusyBox)"
if ! busybox_verify x86_64 "$BB" || ! "$BB" true 2>/dev/null; then
    printf '  skip  %s missing or not executable here — run: make busybox\n' "$BB"
else
    ln -s "$BB" "$WORK/busybox"
    # bb EXPECTED MESSAGE SCRIPT
    bb() {
        local out
        out=$(cd "$WORK" && timeout 20 ./busybox sh -c "$3" 2>/dev/null) || out+=" rc=$?"
        assert_eq "$out" "$1" "$2"
    }
    bb "143" 'background PID in $! and exit status from wait' 'sleep 9 & kill $!; wait $!; echo $?'
    bb "7"   'wait after the child has exited'      '(exit 7) & p=$!; sleep 0.2; wait $p; echo $?'
    bb "ok"  'negated function call'                'f() { return 0; }; if ! f; then echo bad; else echo ok; fi'
    bb "ok"  'exit status of var=$(cmd)'            'if x=$(false); then echo bad; else echo ok; fi'
    bb "ok"  'fallback after var=$(cmd)'            'x=$(false) || echo ok'
    bb "a"   'elif runs one branch'                 'if true; then echo a; elif true; then echo b; else echo c; fi'
    bb "ok"  'command -v finds a command'           'command -v cat >/dev/null && echo ok'
    bb "ok"  'command -v rejects an unknown one'    'command -v no_such_cmd >/dev/null || echo ok'
    bb "hi"  'variable with a leading underscore'   '_x=hi; echo "$_x"'
    bb "ok"  'trap handler'                         'trap "echo ok" USR1; kill -USR1 $$'
    bb "3000" 'arithmetic in a loop'                'i=0; while [ $i -lt 3000 ]; do i=$((i+1)); done; echo $i'
    bb "num" 'case with a character class'          'case 42 in [0-9]*) echo num;; *) echo other;; esac'
    bb "ok"  'comparison of a multi-line string'    'a=$(printf "1\n2"); [ "$a" = "1
2" ] && echo ok'
    bb "ok"  'line continuation after a pipeline'   'echo pat | grep -q pat \
        && echo ok'
    bb "200000" 'pipe above 64 KB does not hang'    'v=$(head -c 200000 /dev/zero | tr "\0" a); printf %s "$v" | wc -c'
    bb "b"   'awk'                                  'echo a b | awk "{print \$2}"'
fi

# ── Leftovers ────────────────────────────────────────────────────────────────
begin_test "no Toybox code left"
hits=$(cd "$REPO" && grep -rliE 'toybox' lib scripts Makefile .github tests/custom tests/001_smoke.sh .githooks CLAUDE.md README.md || true)
assert_eq "$hits" "" "lib, scripts, Makefile, CI, hooks, VM tests and main docs"

begin_test "no redirect from /proc/self in VM tests"
# The shell opens the file before it starts the command, so the command reads
# the data of a process image that no longer exists. Use /proc/\$\$/ instead.
hits=$(cd "$REPO" && grep -nE '<[[:space:]]*"?/proc/self/' tests/custom/*.sh | grep -vE '^[^:]*:[0-9]+:[[:space:]]*#' || true)
assert_eq "$hits" "" "none found"

finish
