#!/bin/bash
# KT-014 — random configs only fail for kernel reasons.
#
# CAPs: cap.config.random-bootable
#
# Runs the real lib/vm.sh with a fake QEMU to see the CPU it asks for, and builds the
# config lines the way lib/build.sh does: sampled options first, then the fragments.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
tmpdir; T="$_LAST_TMPDIR"; mkdir -p "$T/bin"

# ── CPU model ────────────────────────────────────────────────────────────────
cat > "$T/bin/qemu" <<'S'
#!/bin/bash
echo "$*" > "$ARGS"
for a in "$@"; do case $a in file:*) printf 'BOOT_OK: x\n> TEST RUN: a\n< TEST PASS: a\nTEST_DONE\n' > "${a#file:}";; esac; done
S
chmod +x "$T/bin/qemu"
for q in x86_64 i386 aarch64 riscv64; do ln -s qemu "$T/bin/qemu-system-$q"; done
boot() { # arch → $args
    local d="$T/build/tinyconfig-$1"
    mkdir -p "$d/arch/x86/boot" "$d/arch/arm64/boot" "$d/arch/riscv/boot"
    touch "$d/arch/x86/boot/bzImage" "$d/arch/arm64/boot/Image" "$d/arch/riscv/boot/Image" \
        "$T/build/initramfs-tinyconfig-$1.cpio.gz"
    echo STATUS=PASS > "$d/build.status"
    rm -f "$T/args"
    PATH="$T/bin:$PATH" ARGS="$T/args" BUILD_DIR="$T/build" TIMEOUT=5 \
        "$REPO/lib/vm.sh" tinyconfig "$1" >/dev/null 2>&1 || true
    args=$(cat "$T/args" 2>/dev/null || true)
}

begin_test "x86 VMs get a full CPU, with and without KVM"
for a in x86_64 i386; do
    boot "$a"; assert_contains "$args" "-cpu max " "$a: -cpu max"
done
assert_eq "$(grep -c 'QEMU_CPU_FLAGS=(-cpu max)' "$REPO/lib/vm.sh")" 2 "set outside the KVM check"

begin_test "other architectures keep their CPU"
boot arm64; assert_contains "$args" "-cpu cortex-a57 " "arm64: cortex-a57"
boot riscv; assert_not_contains "$args" "-cpu" "riscv: QEMU default"

# ── Options that cannot pass ─────────────────────────────────────────────────
# Value an option ends up with when a random config picked it (last line wins).
picked() { # arch option
    { echo "CONFIG_$2=y"; cat "$REPO/configs/rand500config.config" "$REPO/configs/rand500config-$1.config"; } \
        | sed -n "s/^CONFIG_$2=//p" | tail -1
}

begin_test "options that cannot pass in our VMs are switched off"
for a in x86_64 i386 arm64 riscv; do
    for o in REED_SOLOMON_TEST RCU_REF_SCALE_TEST RCU_SCALE_TEST; do
        assert_eq "$(picked "$a" "$o")" n "$a: $o"
    done
done
for a in x86_64 i386; do
    assert_eq "$(picked "$a" DEBUG_TEST_DRIVER_REMOVE)" n "$a: DEBUG_TEST_DRIVER_REMOVE"
done
assert_eq "$(picked riscv ARCH_RV32I)" n "riscv: 32-bit"
assert_eq "$(picked riscv ARCH_RV64I)" y "riscv: 64-bit"
assert_eq "$(picked riscv BUILTIN_DTB)" n "riscv: BUILTIN_DTB"

begin_test "options that find real bugs stay in"
for a in arm64 riscv; do
    assert_eq "$(picked "$a" DEBUG_TEST_DRIVER_REMOVE)" y "$a: DEBUG_TEST_DRIVER_REMOVE"
done
for o in SENSORS_F71805F SENSORS_SMSC47M1 RISCV_ISA_SV57 BPF_JIT KVM; do
    assert_eq "$(picked riscv "$o")" y "riscv: $o"
done
assert_eq "$(picked x86_64 X86_NATIVE_CPU)" y "x86_64: X86_NATIVE_CPU"
assert_eq "$(picked i386 MATOM)" y "i386: MATOM"

begin_test "the namespace variant gets the same exclusions"
assert_contains "$(cat "$REPO/lib/build.sh")" "NS_BASE=rand500config" "rand500nsconfig is based on rand500config"

finish
