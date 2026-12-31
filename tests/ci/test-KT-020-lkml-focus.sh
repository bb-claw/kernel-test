#!/bin/bash
# KT-020 — focus tests, weekly feedback and the ranking of the kernel lists.
#
# CAPs: cap.vm-tests.focus, cap.dev-cycle.lkml-scan
#
# No kernel, no network: fake mail folders, made-up serial logs, a fake QEMU.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
tmpdir; T="$_LAST_TMPDIR"

run() { rc=0; OUT=$("$@" 2>&1) || rc=$?; }

# ── lkml-scan ─────────────────────────────────────────────────────────────────

n=0
mail() {   # mail FOLDER DAYS_AGO SUBJECT
    n=$((n + 1)); mkdir -p "$T/mail/$1/"{cur,new,tmp}
    { printf 'From: Some One <some.one@example.org>\nSubject: %s\n' "$3"
      printf 'Date: %s\n\nSubject: [PATCH] body: not a header\n' "$(LC_ALL=C date -d "$2 days ago" '+%a, %d %b %Y %H:%M:%S %z')"
    } > "$T/mail/$1/new/$n"
    touch -d "$2 days ago" "$T/mail/$1/new/$n"
}
mail L_A 1 '[PATCH 7.3 010/300] io_uring/net: one'
mail L_A 1 '[PATCH 7.4 011/310] io_uring/net: one'        # same patch, other series
mail L_B 2 '[PATCH v2 2/3] io_uring: two'
mail L_B 2 $'[PATCH v2 3/3] io_uring: a title that is\n folded over two lines'
mail L_B 2 '[PATCH v2 0/3] io_uring: cover letter'
mail L_B 2 'Re: [PATCH v2 2/3] io_uring: two'
mail L_B 1 '[PATCH] newarea: something'
mail L_B 1 '[PATCH] drm/i915: something'
mail L_B 40 '[PATCH] tty: too old'
mail L_B 1 '[REGRESSION] tty: output stops'
mail L_B 1 'Re: [REGRESSION] tty: output stops'
state() { find "$T/mail" -type f -printf '%p %T@ %s\n' | sort; find "$T/mail" -type f -exec sha256sum {} + | sort; }

begin_test "lkml-scan ranks areas"
before=$(state)
run env LKML_MAILDIRS="$T/mail/L_*" "$REPO/scripts/lkml-scan.sh"
assert_eq "$rc" 0 "exit code"
assert_contains "$OUT" "10 mails, 5 different patches" "one title counts once, cover letters and replies do not"
assert_contains "$(tr -s ' ' <<< "$OUT")" "3 io_uring 520" "io_uring: 3 patches, test 520"
assert_contains "$(tr -s ' ' <<< "$OUT")" "1 newarea no test" "an unknown area has no test"
assert_contains "$OUT" "Not possible in a small VM: drivers" "hardware areas are listed apart"
assert_not_contains "$OUT" "too old" "old mail is ignored"
assert_eq "$(grep -c 'REGRESSION' <<< "$OUT")" 1 "bug report shown once, without the reply"
assert_not_contains "$OUT" "example.org" "no addresses in the output"
assert_eq "$(state)" "$before" "mail folder unchanged"

begin_test "lkml-scan without usable mail"
run env LKML_MAILDIRS= "$REPO/scripts/lkml-scan.sh"
assert_eq "$rc" 2 "variable not set: exit 2"
assert_contains "$OUT" "local.mk" "says where to set it"
run env LKML_MAILDIRS="$T/none/*" "$REPO/scripts/lkml-scan.sh"
assert_eq "$rc" 2 "no folder: exit 2"
rm -r "$T/mail"; mail L_A 5 '[PATCH] tty: x'
run env LKML_MAILDIRS="$T/mail/L_*" "$REPO/scripts/lkml-scan.sh"
assert_eq "$rc" 0 "old mail: still ranked"
assert_contains "$OUT" "is the mail sync running" "old mail: warning"

# ── Feedback ──────────────────────────────────────────────────────────────────

R="$T/reports"
report() {   # report NAME FAILED_TESTS LOG_LINE...
    local d="$R/$1" failed="$2"; shift 2
    mkdir -p "$d"; : > "$d/build-focusconfig-x86_64.log"
    printf 'BOOT=PASS\nFAIL_REASON=\nFAILED_TESTS=%s\n' "$failed" > "$d/vmstatus-focusconfig-x86_64.txt"
    printf '%s\r\n' "$@" > "$d/dmesg-focusconfig-x86_64.txt"
}
feedback() { run env REPORT_DIR="$R" "$REPO/scripts/focus-feedback.sh" "$@"; }

W1=mainline-7.4-2026-12-20_10-00-00-v7.4-rc7
W2=mainline-7.5-2027-01-04_10-00-00-v7.5-rc1
begin_test "feedback of the first run"
report $W1 "520_focus-io-uring 100_network-loopback" \
    "ok: tcp-data: fine" "FAIL: io_uring-seqpacket-waitall: got 120, want 50" \
    "FAIL: perf-attach-exit: nothing" "skip: pidfd-get-exe: new in 7.5"
feedback "$R/$W1"
assert_eq "$rc" 0 "exit code"
assert_contains "$OUT" "this is the first focus run" "nothing to compare with"
assert_contains "$OUT" "Result: 3 failed, 3 of them new, 1 checks passed" "counts, a skip is not a pass"
assert_contains "$OUT" "known: fixed in 7.5" "known bug: reason"
assert_contains "$OUT" "https://lore.kernel.org/r/20261226034232" "known bug: link"
assert_contains "$OUT" "UNKNOWN: search the kernel lists" "unknown failure: next step"
assert_contains "$OUT" "100_network-loopback: normal VM test" "failures of other tests are shown"

begin_test "feedback compared with the last run"
report stable-7.4-2027-01-02_10-00-00-v7.4.1 "" "ok: perf-attach-exit: other label, must not be used"
report $W2 "510_focus-tcp 550_focus-perf" \
    "FAIL: tcp-data: wrong" "ok: io_uring-seqpacket-waitall: got 50" "FAIL: perf-attach-exit: nothing"
feedback "$R/$W2"
assert_contains "$OUT" "v7.4-rc7, run of 2026-12-20" "compared with the run of the same label"
assert_contains "$OUT" "Result: 2 failed, 1 of them new" "counts"
section() { awk -v s="$1" 'index($0, s) == 1 { on = 1; next } /^[A-Z]/ { on = 0 } on' <<< "$OUT"; }
assert_contains "$(section 'NEW failures')" "tcp-data" "new failure"
assert_contains "$(section 'Still failing')" "perf-attach-exit" "still failing"
assert_contains "$(section 'Fixed since')" "io_uring-seqpacket-waitall" "fixed"
assert_not_contains "$(section 'Fixed since')" "tcp-data" "a failure is not fixed"

begin_test "a run without results never looks good"
W3=mainline-7.5-2027-01-11_10-00-00-v7.5-rc2
mkdir -p "$R/$W3"; : > "$R/$W3/build-focusconfig-x86_64.log"
feedback "$R/$W3"
assert_contains "$OUT" "NOT TESTED" "build failure"
report $W3 "" "ok: nothing from the focus tests"
feedback "$R/$W3"
assert_contains "$OUT" "NOT TESTED: no focus check ran" "tests did not run"
stamp=$(date -u -d "@$(date -d '2027-01-04 10:00:00' +%s)" +%Y-%m-%dT%H:%M:%SZ)   # report dirs use local time
feedback --stamp "$stamp"
assert_contains "$OUT" "Linux v7.5-rc1" "--stamp prints that run"
feedback --stamp 2027-02-01T10:00:00Z
assert_eq "$rc" 2 "--stamp of a run without report: exit 2"
assert_not_contains "$OUT" "Result:" "and no older result instead"

# ── VM tests ──────────────────────────────────────────────────────────────────

begin_test "560 finds reports in the kernel log"
mkdir -p "$T/bin" "$T/vm"
# shellcheck disable=SC2016  # expanded when the stub runs
printf '#!/bin/sh\ncat "$LOG"\n' > "$T/bin/dmesg"; chmod +x "$T/bin/dmesg"
sed "s|/tests/focus-enabled|$T/vm/on|; s|/tmp/dmesg-focus.txt|$T/vm/klog|" "$REPO/tests/custom/560_focus-kernel-log.sh" > "$T/vm/560.sh"
klog() { printf '%s\n' "$1" > "$T/log"; run env LOG="$T/log" PATH="$T/bin:$PATH" sh "$T/vm/560.sh"; }
klog 'BUG: x'; assert_contains "$OUT" "skip:" "other profiles: skip"
: > "$T/vm/on"
for l in '[    9.1] BUG: KASAN: slab-use-after-free in perf_x+0x1/0x2' \
         '[    9.1] WARNING: possible circular locking dependency detected' \
         '[    9.1] WARNING: suspicious RCU usage' \
         '[    9.1] WARNING: kernel/fork.c:12 at do_x+0x1/0x2, CPU#0: sh/1' \
         '[    9.1] BUG: sleeping function called from invalid context at x.c:1'; do
    klog "$l"; assert_eq "$rc" 1 "fails: ${l:12:50}"
done
for l in '[    0.1] Linux version 7.4' '[    0.1] Spectre V2 : WARNING: Unprivileged eBPF is enabled' \
         '[    0.1] ODEBUG: selftest passed'; do
    klog "$l"; assert_eq "$rc" 0 "passes: ${l:12:50}"
done
: > "$T/log"; run env LOG="$T/log" PATH="$T/bin:$PATH" sh "$T/vm/560.sh"
assert_eq "$rc" 1 "an empty log is a failure"

begin_test "every check in the program has a stable name"
src=$(cat "$REPO/tests/programs/focus-tests/focus-tests.c")
while IFS='|' read -r name _; do
    name=${name%% *}; [[ -z $name || $name == \#* ]] && continue
    assert_contains "$src" "\"$name\"" "focus-checks.txt: $name exists"
done < "$REPO/tests/focus-checks.txt"

begin_test "only the focus profile gets two CPUs"
cat > "$T/bin/qemu" <<'S'
#!/bin/sh
echo "$*" > "$QEMU_ARGS"
S
chmod +x "$T/bin/qemu"
for q in x86_64 i386 aarch64 riscv64; do ln -s qemu "$T/bin/qemu-system-$q"; done
vm() {   # vm CONFIG [ENV...]
    local c="$1"; shift
    mkdir -p "$T/build/$c-x86_64/arch/x86/boot"
    : > "$T/build/$c-x86_64/arch/x86/boot/bzImage"; : > "$T/build/initramfs-$c-x86_64.cpio.gz"
    env -u VM_SMP PATH="$T/bin:$PATH" QEMU_ARGS="$T/args" BUILD_DIR="$T/build" TIMEOUT=5 "$@" \
        "$REPO/lib/vm.sh" "$c" x86_64 > /dev/null 2>&1 || true
    ARGS=$(cat "$T/args")
}
for c in tinyconfig defconfig kunitconfig localconfig; do
    vm $c; assert_contains "$ARGS" "-m 512M -smp 1" "$c: 512M, 1 CPU as before"
done
vm focusconfig;          assert_contains "$ARGS" "-m 2G -smp 2" "focusconfig: 2G, 2 CPUs"
vm focusconfig VM_SMP=1; assert_contains "$ARGS" "-smp 1" "VM_SMP overrides"

finish
