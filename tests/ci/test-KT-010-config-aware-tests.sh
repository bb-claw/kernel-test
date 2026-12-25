#!/bin/bash
# KT-010 — VM tests must not fail on a healthy kernel with a valid config.
#
# CAPs: cap.vm-tests.config-aware
#
# Compiles the real C helpers with the syscalls replaced by fakes (ld --wrap),
# so each kernel config is simulated without a kernel: CONFIG_NET=n,
# CONFIG_COMPAT_32BIT_TIME=n, and a TASK_CLOCK that only moves on timer ticks.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
tmpdir; WORK="$_LAST_TMPDIR"

if ! command -v gcc > /dev/null; then
    begin_test "gcc"
    printf '  skip  gcc not installed\n'
    finish
    exit
fi

# run CMD... — sets OUT and RC.
run() { RC=0; OUT=$(timeout 60 "$@" 2>&1) || RC=$?; }

# ── 490_bpf ──────────────────────────────────────────────────────────────────
cat > "$WORK/bpf-fake.c" <<'C'
#include <errno.h>
#include <stdlib.h>
long __wrap_syscall(long nr, ...);
int __wrap_socket(int d, int t, int p);
long __wrap_syscall(long nr, ...)
{
	(void)nr;
	errno = atoi(getenv("BPF_ERRNO"));
	return errno ? -1 : 100;
}
int __wrap_socket(int d, int t, int p)
{
	(void)d; (void)t; (void)p;
	errno = atoi(getenv("SOCKET_ERRNO"));
	return errno ? -1 : 101;
}
C
gcc -O1 -w -pthread -o "$WORK/bpf" "$REPO/tests/programs/syscall-tests/syscall-tests.c" \
    "$WORK/bpf-fake.c" -Wl,--wrap=syscall,--wrap=socket
EINVAL=22 ENOSYS=38

begin_test "bpf: CONFIG_NET=n is a skip"
run env BPF_ERRNO=$EINVAL SOCKET_ERRNO=$ENOSYS "$WORK/bpf" bpf
assert_eq "$RC" 0 "exit 0"
assert_contains "$OUT" "skip: CONFIG_NET=n" "skip names the config"

begin_test "bpf: EINVAL with networking is still a failure"
run env BPF_ERRNO=$EINVAL SOCKET_ERRNO=0 "$WORK/bpf" bpf
assert_eq "$RC" 1 "exit 1"
assert_contains "$OUT" "FAIL: bpf(BPF_PROG_LOAD) errno=22" "verifier regression not hidden"

begin_test "bpf: accepted program passes"
run env BPF_ERRNO=0 SOCKET_ERRNO=0 "$WORK/bpf" bpf
assert_eq "$RC" 0 "exit 0"

# ── 350_ns-time ──────────────────────────────────────────────────────────────
# 64-bit hosts have no clock_gettime64, so give it a fake number.
cat > "$WORK/time.c" <<C
#define main ns_time_main
#include "$REPO/tests/ns/ns-time.c"
#undef main
C
cat >> "$WORK/time.c" <<'C'
#include <stdarg.h>
#include <stdlib.h>
long __wrap_syscall(long nr, ...);
long __wrap_syscall(long nr, ...)
{
	va_list ap;
	int e = atoi(getenv(nr == SYS_clock_gettime64 ? "ERR64" : "ERR32"));
	if (e) {
		errno = e;
		return -1;
	}
	va_start(ap, nr);
	(void)va_arg(ap, int);
	if (nr == SYS_clock_gettime64)
		va_arg(ap, long long *)[0] = 164;
	else
		va_arg(ap, long *)[0] = 132;
	va_end(ap);
	return 0;
}
int main(void)
{
	long long sec = 0;
	if (raw_monotonic_sec(&sec) < 0) {
		printf("error %d\n", errno);
		return 1;
	}
	printf("sec=%lld\n", sec);
	return 0;
}
C
gcc -O1 -w -pthread -USYS_clock_gettime64 -DSYS_clock_gettime64=99403 -o "$WORK/time" "$WORK/time.c" -Wl,--wrap=syscall

begin_test "ns-time: works without the time32 syscall (COMPAT_32BIT_TIME=n)"
run env ERR64=0 ERR32=$ENOSYS "$WORK/time"
assert_eq "$OUT" "sec=164" "clock_gettime64 result used"

begin_test "ns-time: falls back when clock_gettime64 is missing"
run env ERR64=$ENOSYS ERR32=0 "$WORK/time"
assert_eq "$OUT" "sec=132" "time32 result used"

begin_test "ns-time: a real clock error is still a failure"
run env ERR64=$EINVAL ERR32=0 "$WORK/time"
assert_eq "$RC" 1 "EINVAL is not hidden by the fallback"

# ── 400_perf-events ──────────────────────────────────────────────────────────
cat > "$WORK/perf-fake.c" <<'C'
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>
long __wrap_syscall(long nr, ...);
ssize_t __wrap_read(int fd, void *buf, size_t n);
long __wrap_syscall(long nr, ...)
{
	(void)nr;
	return 100;
}
ssize_t __wrap_read(int fd, void *buf, size_t n)
{
	static int calls;
	int tick = atoi(getenv("TICK_AFTER"));
	(void)fd;
	*(uint64_t *)buf = (tick && ++calls >= tick) ? 4000000 : 0;
	return (ssize_t)n;
}
C
gcc -O2 -w -o "$WORK/perf" "$REPO/tests/programs/perf-event/perf-event.c" \
    "$WORK/perf-fake.c" -Wl,--wrap=syscall,--wrap=read

begin_test "perf: waits for the first tick of a coarse clock"
run env TICK_AFTER=200 "$WORK/perf"
assert_eq "$RC" 0 "exit 0"
assert_eq "$OUT" 4000000 "count after the tick reported"

begin_test "perf: a counter that never moves is still a failure"
run env TICK_AFTER=0 "$WORK/perf"
assert_eq "$RC" 1 "exit 1, no endless loop"

finish
