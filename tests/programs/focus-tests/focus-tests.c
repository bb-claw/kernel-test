/*
 * focus-tests: checks for the kernel areas with the most relevant recent
 * changes (KT-020). What is tested and why: docs/specs/lkml-focus-<date>.md
 *
 * Usage: focus-tests tcp|mptcp|io_uring|mounts|overlay|pidfd|tty|perf
 *
 * Every result line is "ok|FAIL|skip: <check>: <text>". The check names are
 * keys in tests/focus-checks.txt; scripts/focus-feedback.sh compares them
 * between runs, so do not rename them.
 *
 * The kernel ABI is defined here, because musl-gcc does not find the kernel
 * headers and older ones lack the newest parts.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <sys/xattr.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

/* Same numbers on all architectures (added after the tables were unified) */
#define NR_IO_URING_SETUP 425
#define NR_IO_URING_ENTER 426
#define NR_OPEN_TREE 428
#define NR_MOVE_MOUNT 429
#define NR_PIDFD_OPEN 434
#define NR_PIDFD_GETFD 438

static int g_fails;

/* ── Output ─────────────────────────────────────────────────────────────── */

__attribute__((format(printf, 3, 4))) static void
result(int good, const char *check, const char *fmt, ...)
{
	va_list ap;

	printf("%s: %s: ", good ? "ok" : "FAIL", check);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
	if (!good)
		g_fails++;
}

__attribute__((format(printf, 2, 3))) static void skip(const char *check,
						       const char *fmt, ...)
{
	va_list ap;

	printf("skip: %s: ", check);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
}

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

/* For changes of behaviour that are no bug on older kernels. */
static int kernel_before(int major, int minor)
{
	struct utsname u;
	char *end;
	long a, b;

	uname(&u);
	a = strtol(u.release, &end, 10);
	b = *end == '.' ? strtol(end + 1, NULL, 10) : 0;
	return a < major || (a == major && b < minor);
}

/* A race between CPUs cannot be tested on one: a pass would mean nothing. */
static int one_cpu(const char *check)
{
	if (sysconf(_SC_NPROCESSORS_ONLN) >= 2)
		return 0;
	skip(check, "needs 2 CPUs");
	return 1;
}

/* ── TCP and MPTCP ──────────────────────────────────────────────────────── */

#define PORT 5001
#define CONNECTIONS 1000
#define BIG 65536
#define SMALL 100
#define TCP_TIME_LIMIT 40.0

static int g_proto; /* 0 = TCP, IPPROTO_MPTCP = 262 */

/* Returns the listening socket or -errno. */
static int listener(int family, int v6only, const char *cong)
{
	struct sockaddr_in6 a6;
	struct sockaddr_in a4;
	int r, e;
	int s = socket(family, SOCK_STREAM, g_proto);

	if (s < 0)
		return -errno;
	memset(&a6, 0, sizeof(a6));
	a6.sin6_family = AF_INET6;
	a6.sin6_port = htons(PORT);
	memset(&a4, 0, sizeof(a4));
	a4.sin_family = AF_INET;
	a4.sin_port = htons(PORT);
	if (cong && setsockopt(s, IPPROTO_TCP, TCP_CONGESTION, cong,
			       (socklen_t)strlen(cong)) < 0) {
		e = errno;
		close(s);
		return -e;
	}
	if (family == AF_INET6) {
		setsockopt(s, IPPROTO_IPV6, IPV6_V6ONLY, &v6only,
			   sizeof(v6only));
		r = bind(s, (const struct sockaddr *)&a6, sizeof(a6));
	} else {
		r = bind(s, (const struct sockaddr *)&a4, sizeof(a4));
	}
	if (r < 0 || listen(s, 64) < 0) {
		e = errno;
		close(s);
		return -e;
	}
	return s;
}

/* Sends want bytes from c to s and compares them. Returns 1 if all is right. */
static int transfer(int c, int s, size_t want)
{
	static char out[BIG], in[BIG];
	size_t got = 0, i;
	ssize_t n;
	pid_t pid;

	for (i = 0; i < want; i++)
		out[i] = (char)(i * 7 + want);
	/* The socket buffers may be smaller than the data: write in a child */
	pid = fork();
	if (pid == 0) {
		for (i = 0; i < want; i += (size_t)n) {
			n = write(c, out + i, want - i);
			if (n <= 0)
				_exit(1);
		}
		_exit(0);
	}
	while (got < want) {
		n = read(s, in + got, want - got);
		if (n <= 0)
			break;
		got += (size_t)n;
	}
	if (pid > 0)
		waitpid(pid, NULL, 0);
	return pid > 0 && got == want && memcmp(in, out, want) == 0;
}

static void test_tcp(const char *p)
{
	char check[4][24], cong[16] = "";
	struct sockaddr_in a;
	struct linger reset = { 1, 0 };
	struct timeval limit = { 10, 0 };
	double start = now();
	int l, r, i, bad = 0;

	snprintf(check[0], sizeof(check[0]), "%s-bind-conflict", p);
	snprintf(check[1], sizeof(check[1]), "%s-bind-v6only", p);
	snprintf(check[2], sizeof(check[2]), "%s-cong-inherit", p);
	snprintf(check[3], sizeof(check[3]), "%s-data", p);

	l = listener(AF_INET, 0, "reno");
	if (l < 0) {
		if (l == -EAFNOSUPPORT || l == -EPROTONOSUPPORT || l == -EINVAL)
			skip(check[3], "not in this kernel (errno %d)", -l);
		else
			result(0, check[3], "cannot listen, errno %d", -l);
		return;
	}

	r = listener(AF_INET6, 0, NULL);
	if (r == -EAFNOSUPPORT) {
		skip(check[0], "no IPv6");
	} else {
		result(r == -EADDRINUSE, check[0],
		       "IPv6 socket for both protocols on a used IPv4 port: %d, want %d",
		       r, -EADDRINUSE);
		if (r >= 0)
			close(r);
		r = listener(AF_INET6, 1, NULL);
		result(r >= 0, check[1], "IPv6-only socket next to IPv4: %d",
		       r);
		if (r >= 0)
			close(r);
	}

	memset(&a, 0, sizeof(a));
	a.sin_family = AF_INET;
	a.sin_port = htons(PORT);
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	for (i = 0; i < CONNECTIONS && !bad && now() - start < TCP_TIME_LIMIT;
	     i++) {
		int s, c = socket(AF_INET, SOCK_STREAM, g_proto);

		if (c < 0 ||
		    connect(c, (const struct sockaddr *)&a, sizeof(a)) < 0) {
			result(0, check[3], "connection %d: errno %d", i,
			       errno);
			close(c);
			close(l);
			return;
		}
		s = accept(l, NULL, NULL);
		setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit));
		if (i == 0) {
			socklen_t len = sizeof(cong) - 1;

			getsockopt(s, IPPROTO_TCP, TCP_CONGESTION, cong, &len);
			result(strcmp(cong, "reno") == 0, check[2],
			       "listener uses reno, accepted socket uses '%s'",
			       cong);
		}
		if (!transfer(c, s, i % 64 ? SMALL : BIG))
			bad++;
		if (i & 1)
			setsockopt(c, SOL_SOCKET, SO_LINGER, &reset,
				   sizeof(reset));
		close(c);
		close(s);
	}
	close(l);
	result(!bad && i > 0, check[3],
	       "%d connections in %.1f s, %d with wrong data", i, now() - start,
	       bad);
}

/* ── io_uring ───────────────────────────────────────────────────────────── */

#define RING_ENTRIES 8U
#define OP_WAITID 50
#define OP_RECV 27
#define OP_PROVIDE_BUFFERS 31
#define SQE_BUFFER_SELECT (1U << 5)
#define RECV_MULTISHOT 2U
#define ENTER_GETEVENTS 1U
#define ENTER_EXT_ARG 8U
#define RING_MAP_SIZE 65536U

struct ring_sqe {
	uint8_t opcode, flags;
	uint16_t ioprio;
	int32_t fd;
	uint64_t off, addr;
	uint32_t len, op_flags;
	uint64_t user_data;
	uint16_t buf_group, personality;
	uint32_t optlen; /* also file_index */
	uint64_t pad[2];
};

struct ring_cqe {
	uint64_t user_data;
	int32_t res;
	uint32_t flags;
};

struct ring_offsets {
	uint32_t head, tail, mask, entries;
	uint32_t o4, o5, o6,
		o7; /* sq: flags dropped array; cq: overflow cqes */
	uint64_t user_addr;
};

struct ring_params {
	uint32_t sq_entries, cq_entries, flags, cpu, idle, features, wq_fd;
	uint32_t resv[3];
	struct ring_offsets sq, cq;
};

struct ring_wait {
	uint64_t sigmask;
	uint32_t sigmask_size, min_wait;
	uint64_t timeout;
};

static struct {
	struct ring_params p;
	char *sq, *cq;
	struct ring_sqe *sqes;
	long fd;
} g_ring;

static uint32_t *ring_u32(char *base, uint32_t off)
{
	return (uint32_t *)(void *)(base + off);
}

static int ring_open(void)
{
	void *sq, *cq, *sqes;
	int fd;

	g_ring.fd = syscall(NR_IO_URING_SETUP, RING_ENTRIES, &g_ring.p);
	if (g_ring.fd < 0)
		return -errno;
	fd = (int)g_ring.fd;
	sq = mmap(NULL, RING_MAP_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd,
		  0);
	cq = mmap(NULL, RING_MAP_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd,
		  0x8000000);
	sqes = mmap(NULL, RING_ENTRIES * sizeof(struct ring_sqe),
		    PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0x10000000);
	if (sq == MAP_FAILED || cq == MAP_FAILED || sqes == MAP_FAILED)
		return -ENOMEM;
	g_ring.sq = (char *)sq;
	g_ring.cq = (char *)cq;
	g_ring.sqes = (struct ring_sqe *)sqes;
	return 0;
}

/* Runs one request, waits up to 2 s. Returns 0 and *res, or -1 (no result). */
static int ring_run(const struct ring_sqe *sqe, int *res)
{
	struct {
		int64_t sec, nsec;
	} ts = { 2, 0 };
	struct ring_wait w;
	uint32_t *tail = ring_u32(g_ring.sq, g_ring.p.sq.tail);
	uint32_t *cq_head = ring_u32(g_ring.cq, g_ring.p.cq.head);
	uint32_t i = *tail & (RING_ENTRIES - 1), head;
	const struct ring_cqe *cqe;

	g_ring.sqes[i] = *sqe;
	ring_u32(g_ring.sq, g_ring.p.sq.o6)[i] = i;
	__atomic_store_n(tail, *tail + 1, __ATOMIC_RELEASE);
	memset(&w, 0, sizeof(w));
	w.timeout = (uint64_t)(uintptr_t)&ts;
	syscall(NR_IO_URING_ENTER, g_ring.fd, 1U, 1U,
		ENTER_GETEVENTS | ENTER_EXT_ARG, &w, sizeof(w));

	head = *cq_head;
	if (head == __atomic_load_n(ring_u32(g_ring.cq, g_ring.p.cq.tail),
				    __ATOMIC_ACQUIRE))
		return -1;
	cqe = (const struct ring_cqe *)(const void *)(g_ring.cq +
						      g_ring.p.cq.o5);
	*res = cqe[head & (g_ring.p.cq_entries - 1)].res;
	__atomic_store_n(cq_head, head + 1, __ATOMIC_RELEASE);
	return 0;
}

static void ring_result(const char *check, int no_result, int res, int want)
{
	if (no_result)
		result(0, check, "no completion within 2 s, want %d", want);
	else if (res == -EINVAL)
		skip(check, "not in this kernel");
	else
		result(res == want, check, "got %d, want %d", res, want);
}

static void test_io_uring(void)
{
	static char buf[4096];
	struct ring_sqe sqe;
	siginfo_t info;
	int sv[2], r, res = 0;
	pid_t child;

	r = ring_open();
	if (r == -ENOSYS || r == -EPERM) {
		skip("io_uring-seqpacket-waitall", "no io_uring (errno %d)",
		     -r);
		return;
	}
	if (r < 0) {
		result(0, "io_uring-seqpacket-waitall", "setup: errno %d", -r);
		return;
	}

	/* A short receive of one record must not be filled up with the next */
	if (socketpair(AF_UNIX, SOCK_SEQPACKET, 0, sv) < 0 ||
	    write(sv[0], buf, 50) != 50 || write(sv[0], buf, 100) != 100) {
		skip("io_uring-seqpacket-waitall", "no AF_UNIX socket pair");
		return;
	}
	memset(&sqe, 0, sizeof(sqe));
	sqe.opcode = OP_RECV;
	sqe.fd = sv[1];
	sqe.addr = (uint64_t)(uintptr_t)buf;
	sqe.len = 120;
	sqe.op_flags = MSG_WAITALL;
	r = ring_run(&sqe, &res);
	ring_result("io_uring-seqpacket-waitall", r, res, 50);
	close(sv[0]);
	close(sv[1]);

	/* Same answer as waitid(2) for a child that still runs */
	child = fork();
	if (child == 0) {
		pause();
		_exit(0);
	}
	memset(&sqe, 0, sizeof(sqe));
	memset(&info, 0, sizeof(info));
	sqe.opcode = OP_WAITID;
	sqe.fd = (int)syscall(NR_PIDFD_OPEN, child, O_NONBLOCK);
	sqe.len = 3; /* P_PIDFD */
	sqe.optlen = WEXITED;
	sqe.off = (uint64_t)(uintptr_t)&info;
	r = ring_run(&sqe, &res);
	ring_result("io_uring-waitid-nonblock", r, res, -EAGAIN);
	kill(child, SIGKILL);
	waitpid(child, NULL, 0);
	close(sqe.fd);

	/* The limit of a multishot receive must hold for the last buffer too */
	if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) < 0 ||
	    write(sv[0], buf, 1000) != 1000)
		return;
	memset(&sqe, 0, sizeof(sqe));
	sqe.opcode = OP_PROVIDE_BUFFERS;
	sqe.fd = 1;
	sqe.addr = (uint64_t)(uintptr_t)buf;
	sqe.len = sizeof(buf);
	sqe.buf_group = 1;
	if (ring_run(&sqe, &res) || res < 0) {
		result(0, "io_uring-multishot-limit", "no buffers: %d", res);
		return;
	}
	memset(&sqe, 0, sizeof(sqe));
	sqe.opcode = OP_RECV;
	sqe.fd = sv[1];
	sqe.flags = SQE_BUFFER_SELECT;
	sqe.buf_group = 1;
	sqe.ioprio = RECV_MULTISHOT;
	sqe.optlen = 100;
	r = ring_run(&sqe, &res);
	ring_result("io_uring-multishot-limit", r, res, 100);
	close(sv[0]);
	close(sv[1]);
	close((int)g_ring.fd);
}

/* ── Mounts, overlayfs, pidfd ───────────────────────────────────────────── */

#define WORK "/tmp/focus"
#define ROUNDS 500

static int work_dir(const char *check)
{
	mkdir(WORK, 0755);
	if (mount("tmpfs", WORK, "tmpfs", 0, "") == 0)
		return 0;
	skip(check, "cannot mount tmpfs (errno %d)", errno);
	return 1;
}

static int touch(const char *path)
{
	int fd = open(path, O_CREAT | O_WRONLY | O_CLOEXEC, 0644);

	return fd < 0 ? -1 : close(fd);
}

static void test_mounts(void)
{
	struct stat before, after;
	int i, tree, r, e;
	double start;
	pid_t user;

	if (work_dir("mount-loop"))
		return;

	/* Mount and unmount while another process keeps using the place */
	mkdir(WORK "/m", 0755);
	stat(WORK "/m", &before);
	user = fork();
	if (user == 0) {
		for (;;) {
			int fd = open(WORK "/m/x", O_CREAT | O_RDWR | O_CLOEXEC,
				      0644);

			if (fd >= 0)
				close(fd);
		}
	}
	start = now();
	for (i = 0; i < ROUNDS; i++)
		if (mount("tmpfs", WORK "/m", "tmpfs", 0, "") < 0 ||
		    umount2(WORK "/m", MNT_DETACH) < 0)
			break;
	e = errno;
	kill(user, SIGKILL);
	waitpid(user, NULL, 0);
	stat(WORK "/m", &after);
	if (i < ROUNDS)
		result(0, "mount-loop", "round %d: errno %d", i, e);
	else
		result(before.st_dev == after.st_dev, "mount-loop",
		       "%d mounts and unmounts in %.1f s, all gone afterwards",
		       i, now() - start);

	/* In a child with its own mounts: a success would redirect everybody */
	touch(WORK "/file");
	fflush(stdout);
	user = fork();
	if (user == 0) {
		if (syscall(SYS_unshare, 0x00020000 /* CLONE_NEWNS */) < 0 ||
		    mount(NULL, "/", NULL, MS_REC | MS_PRIVATE, NULL) < 0)
			_exit(2);
		tree = (int)syscall(NR_OPEN_TREE, AT_FDCWD, WORK "/file", 1U);
		if (tree < 0)
			_exit(2);
		r = (int)syscall(NR_MOVE_MOUNT, tree, "", AT_FDCWD,
				 "/proc/self", 4U /* empty source path */);
		_exit(r == 0 ? 1 : 0);
	}
	waitpid(user, &r, 0);
	if (!WIFEXITED(r) || WEXITSTATUS(r) > 1)
		skip("mount-proc-self", "cannot prepare the mount");
	else if (WEXITSTATUS(r) && kernel_before(7, 5))
		skip("mount-proc-self", "allowed, refused only since 7.5");
	else
		result(WEXITSTATUS(r) == 0, "mount-proc-self",
		       "mount on the link /proc/self is %s",
		       WEXITSTATUS(r) ? "allowed, want refused" : "refused");
	umount2(WORK, MNT_DETACH);
}

static void test_overlay(void)
{
	int st, e, copied;
	pid_t pid;

	if (work_dir("overlay-foreign-xattr"))
		return;
	mkdir(WORK "/lower", 0755);
	mkdir(WORK "/upper", 0755);
	mkdir(WORK "/work", 0755);
	mkdir(WORK "/merged", 0755);
	touch(WORK "/lower/file");
	if (mount("overlay", WORK "/merged", "overlay", 0,
		  "lowerdir=" WORK "/lower,upperdir=" WORK
		  "/upper,workdir=" WORK "/work") < 0) {
		skip("overlay-foreign-xattr", "no overlayfs (errno %d)", errno);
		umount2(WORK, MNT_DETACH);
		return;
	}
	pid = fork();
	if (pid == 0) {
		if (setgid(1000) < 0 || setuid(1000) < 0)
			_exit(255);
		_exit(setxattr(WORK "/merged/file", "system.kt", "x", 1, 0) ?
			      errno :
			      0);
	}
	waitpid(pid, &st, 0);
	e = WIFEXITED(st) ? WEXITSTATUS(st) : 255;
	copied = access(WORK "/upper/file", F_OK) == 0;
	result(e == EPERM && !copied, "overlay-foreign-xattr",
	       "other user sets system.kt: errno %d, want %d; file copied up: %s",
	       e, EPERM, copied ? "yes, want no" : "no");
	umount2(WORK "/merged", MNT_DETACH);
	umount2(WORK, MNT_DETACH);
}

static void test_pidfd(void)
{
	static const char *const name[] = { "exe", "cwd", "root" };
	char link[64], got[256], want[256];
	unsigned int i;
	ssize_t a, b;
	int fd, pidfd = (int)syscall(NR_PIDFD_OPEN, getpid(), 0U);

	if (pidfd < 0) {
		skip("pidfd-get", "pidfd_open: errno %d", errno);
		return;
	}
	/* PIDFD_GET_EXE, _CWD, _ROOT = _IO(0xFF, 12..14), new in 7.5 */
	for (i = 0; i < 3; i++) {
		char check[24];

		snprintf(check, sizeof(check), "pidfd-get-%s", name[i]);
		fd = ioctl(pidfd, (int)_IO(0xFF, 12 + i));
		if (fd < 0 && (errno == ENOTTY || errno == EINVAL)) {
			skip(check, "new in 7.5");
			continue;
		}
		if (fd < 0) {
			result(0, check, "errno %d", errno);
			continue;
		}
		snprintf(link, sizeof(link), "/proc/self/fd/%d", fd);
		a = readlink(link, got, sizeof(got) - 1);
		snprintf(link, sizeof(link), "/proc/self/%s", name[i]);
		b = readlink(link, want, sizeof(want) - 1);
		got[a > 0 ? a : 0] = '\0';
		want[b > 0 ? b : 0] = '\0';
		result(a > 0 && strcmp(got, want) == 0 &&
			       (fcntl(fd, F_GETFD) & FD_CLOEXEC),
		       check, "'%s', /proc says '%s'", got, want);
		close(fd);
	}
	/* PIDFD_GETFD_NO_SHARED_FILES: our own fd table must be refused */
	fd = (int)syscall(NR_PIDFD_GETFD, pidfd, 0, 1U);
	if (fd < 0 && errno == EINVAL)
		skip("pidfd-getfd-shared", "new in 7.5");
	else
		result(fd < 0 && errno == ELOOP, "pidfd-getfd-shared",
		       "returned %d, errno %d, want errno %d", fd,
		       fd < 0 ? errno : 0, ELOOP);
	close(pidfd);
}

/* ── tty: TCIOFF and TCOON at the same time ─────────────────────────────── */

#define TTY_ROUNDS 20000
#define TTY_TIME_LIMIT 15.0

static int g_round, g_done, g_stop, g_delay;
static int g_tty;

static void spin(int n)
{
	volatile int i;

	for (i = 0; i < n; i++) {
	}
}

/* The threads spin: with a sleeping barrier the bug does not show. */
static void *tty_other(void *arg)
{
	int k, n;

	for (k = 1;; k++) {
		for (n = 0; __atomic_load_n(&g_round, __ATOMIC_ACQUIRE) != k;
		     n++) {
			if (__atomic_load_n(&g_stop, __ATOMIC_RELAXED))
				return arg;
			if (n > 100000)
				sched_yield(); /* other CPU is busy */
		}
		spin(__atomic_load_n(&g_delay, __ATOMIC_RELAXED));
		ioctl(g_tty, TCXONC, TCIOFF);
		__atomic_store_n(&g_done, k, __ATOMIC_RELEASE);
	}
}

static void test_tty(void)
{
	const char *check = "tty-output-after-tcoon", *name;
	int master, i, n, stuck = 0;
	unsigned int seed = 1;
	struct termios tio;
	pthread_t thread;
	double start;
	char buf[64];

	if (one_cpu(check))
		return;
	master = posix_openpt(O_RDWR | O_NOCTTY | O_NONBLOCK);
	if (master < 0 || grantpt(master) < 0 || unlockpt(master) < 0 ||
	    (name = ptsname(master)) == NULL ||
	    (g_tty = open(name, O_RDWR | O_NOCTTY | O_NONBLOCK)) < 0) {
		skip(check, "no pty (errno %d)", errno);
		return;
	}
	tcgetattr(g_tty, &tio);
	cfmakeraw(&tio);
	tcsetattr(g_tty, TCSANOW, &tio);
	if (pthread_create(&thread, NULL, tty_other, NULL) != 0) {
		skip(check, "no thread");
		return;
	}
	start = now();
	for (i = 1; i <= TTY_ROUNDS && now() - start < TTY_TIME_LIMIT; i++) {
		ioctl(g_tty, TCXONC, TCOOFF);
		__atomic_store_n(&g_delay, rand_r(&seed) % 300,
				 __ATOMIC_RELAXED);
		__atomic_store_n(&g_round, i, __ATOMIC_RELEASE);
		spin(rand_r(&seed) % 600);
		ioctl(g_tty, TCXONC, TCOON);
		for (n = 0; __atomic_load_n(&g_done, __ATOMIC_ACQUIRE) != i;
		     n++)
			if (n > 100000)
				sched_yield(); /* other CPU is busy */
		ioctl(g_tty, TCXONC, TCOON); /* output must run from here on */
		if (write(g_tty, "x", 1) != 1) {
			stuck++;
			ioctl(g_tty, TCXONC, TCOOFF);
			ioctl(g_tty, TCXONC, TCOON);
		}
		while (read(master, buf, sizeof(buf)) > 0) {
		}
	}
	__atomic_store_n(&g_stop, 1, __ATOMIC_RELAXED);
	pthread_join(thread, NULL);
	result(stuck == 0, check,
	       "output still stopped in %d of %d rounds, %.1f s", stuck, i - 1,
	       now() - start);
	close(g_tty);
	close(master);
}

/* ── perf: attach to tasks that exit ────────────────────────────────────── */

#define PERF_SECONDS 8.0

struct perf_attr {
	uint32_t type, size;
	uint64_t config, period, sample_type, read_format, flags;
	uint8_t pad[80];
};

static int perf_open(uint64_t config, uint64_t flags, pid_t pid)
{
	struct perf_attr a;

	memset(&a, 0, sizeof(a));
	a.type = 1; /* PERF_TYPE_SOFTWARE */
	a.size = sizeof(a);
	a.config = config;
	a.flags = flags;
	return (int)syscall(SYS_perf_event_open, &a, pid, -1, -1, 0UL);
}

__attribute__((noreturn)) static void perf_child(void)
{
	pid_t pid;
	int i;

	perf_open(3 /* context switches */, 2 /* inherit */, 0);
	pid = fork();
	for (i = 0; i < 20; i++)
		sched_yield();
	if (pid > 0)
		waitpid(pid, NULL, 0);
	_exit(0);
}

/* A use-after-free here is seen by KASAN, not by this function: see
 * tests/custom/560_focus-kernel-log.sh. */
static void test_perf(void)
{
	long attached = 0, refused = 0;
	double end = now() + PERF_SECONDS;
	pid_t pid;
	int i, fd;

	if (one_cpu("perf-attach-exit"))
		return;
	fd = perf_open(1 /* task clock */, 0, 0);
	if (fd < 0) {
		skip("perf-attach-exit", "perf_event_open: errno %d", errno);
		return;
	}
	close(fd);
	while (now() < end) {
		pid = fork();
		if (pid == 0)
			perf_child();
		if (pid < 0)
			break;
		for (i = 0; i < 8; i++) {
			fd = perf_open(1, 0, pid);
			if (fd < 0) {
				refused++;
				continue;
			}
			attached++;
			close(fd);
		}
		waitpid(pid, NULL, 0);
	}
	result(attached > 0, "perf-attach-exit",
	       "%ld counters attached to exiting tasks, %ld too late", attached,
	       refused);
}

/* ── main ───────────────────────────────────────────────────────────────── */

int main(int argc, char *argv[])
{
	const char *cmd = argc == 2 ? argv[1] : "";

	setvbuf(stdout, NULL, _IOLBF, 0);
	signal(SIGPIPE, SIG_IGN);
	if (strcmp(cmd, "tcp") == 0) {
		test_tcp("tcp");
	} else if (strcmp(cmd, "mptcp") == 0) {
		g_proto = 262;
		test_tcp("mptcp");
	} else if (strcmp(cmd, "io_uring") == 0) {
		test_io_uring();
	} else if (strcmp(cmd, "mounts") == 0) {
		test_mounts();
	} else if (strcmp(cmd, "overlay") == 0) {
		test_overlay();
	} else if (strcmp(cmd, "pidfd") == 0) {
		test_pidfd();
	} else if (strcmp(cmd, "tty") == 0) {
		test_tty();
	} else if (strcmp(cmd, "perf") == 0) {
		test_perf();
	} else {
		fprintf(stderr,
			"usage: focus-tests tcp|mptcp|io_uring|mounts|overlay|pidfd|tty|perf\n");
		return 2;
	}
	return g_fails ? 1 : 0;
}
