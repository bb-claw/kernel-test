#!/bin/bash
# KT-015 — riscv kernels build with LLD and GCC 16, and the report names the right linker.
#
# CAPs: cap.build.linker
#
# Runs the real lib/build.sh with fake tools: "make" logs its arguments and stops at the
# kernel image, so the final .config and the linker choice can be inspected.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
setup_git_stub
setup_kernel_tree
tmpdir; T="$_LAST_TMPDIR"
VDSO="$KERNEL_TREE/arch/riscv/kernel/vdso/Makefile"; mkdir -p "${VDSO%/*}"

mkdir -p "$T/bin"
cat > "$T/bin/make" <<'S'
#!/bin/bash
printf '%s\n' "$*" >> "$MAKE_LOG"
o=; for a in "$@"; do case $a in O=*) o=${a#O=};; esac; done
case " $* " in *" Image "*|*" bzImage "*) exit 1;; esac
[ -z "$o" ] || touch "$o/.config"
S
printf '#!/bin/bash\necho "LLD 23.1.7 (compatible with GNU linkers)"\n' > "$T/bin/ld.lld"
for t in ccache gcc riscv64-linux-gnu-gcc aarch64-linux-gnu-gcc; do
    printf '#!/bin/bash\nexit 0\n' > "$T/bin/$t"
done
printf '#!/bin/bash\nexit 0\n' > "$T/llvm-objcopy"
chmod +x "$T/bin/"* "$T/llvm-objcopy"
# PATH without any real llvm-objcopy, so the test controls whether it exists.
mkdir "$T/sys"
for f in /usr/bin/* /bin/*; do
    n=${f##*/}
    case $n in llvm-objcopy*|ld.lld*|make|gcc|ccache) continue;; esac
    if [[ -f $f && ! -e $T/sys/$n ]]; then ln -s "$f" "$T/sys/$n"; fi
done

# build ARCH [USE_LLD] [OBJCOPY yes|no] → $conf, $args, $linker
build() {
    local b="$T/build"; rm -rf "$b" "$T/make.log" "$T/bin/llvm-objcopy"
    [[ ${3:-yes} == no ]] || ln -s "$T/llvm-objcopy" "$T/bin/llvm-objcopy"
    # build.sh expects a BUILD_DIR relative to the working directory
    (cd "$T" && PATH="$T/bin:$T/sys" MAKE_LOG="$T/make.log" USE_LLD="${2:-1}" GCC=gcc BUILD_DIR=build \
        CACHE_DIR="$T/cache" CCACHE_DIR="$T/cache" RUN_STAMP=2026-01-01T10:00:00Z NO_CONFIG_CACHE=1 \
        bash "$REPO/lib/build.sh" tinyconfig "$1") > "$T/out" 2>&1 || true
    conf=$(cat "$b/tinyconfig-$1/.config" 2>/dev/null || true)
    args=$(grep -E ' (bz)?Image' "$T/make.log" || true)
    linker=$(sed -n 's/^LINKER=//p' "$b/tinyconfig-$1/build.status" | tail -1)
}
OFF=CONFIG_RISCV_USER_CFI=n

begin_test "affected kernel: RISCV_USER_CFI is off for riscv with LLD only"
# shellcheck disable=SC2016  # literal make variables
printf '      cmd_vdsold_and_check = $(LD) $(CFI_FULL) $(ld_flags) -T $@\n' > "$VDSO"
build riscv;   assert_contains "$conf" "$OFF" "riscv, LLD: off"
assert_contains "$args" "LD=ld.lld OBJCOPY=llvm-objcopy" "riscv, LLD: really linked with LLD"
assert_eq "$linker" lld "riscv, LLD: recorded as lld"
build riscv 0; assert_not_contains "$conf" "$OFF" "riscv, BFD: untouched"
assert_not_contains "$args" "LD=ld.lld" "riscv, BFD: no LLD"
assert_eq "$linker" bfd "riscv, BFD: recorded as bfd"
build arm64;   assert_not_contains "$conf" "$OFF" "arm64, LLD: untouched"

begin_test "fixed kernel: RISCV_USER_CFI stays on"
# shellcheck disable=SC2016
printf '      cmd_vdsold_and_check = $(LD) $(ld_flags) -T $@\n' > "$VDSO"
build riscv; assert_not_contains "$conf" "$OFF" "no workaround"
rm "$VDSO"
build riscv; assert_not_contains "$conf" "$OFF" "older kernel without the file"

begin_test "without llvm-objcopy only x86 uses LLD, and build.status says so"
for a in arm64 riscv; do
    build "$a" 1 no
    assert_not_contains "$args" "LD=ld.lld" "$a: BFD"
    assert_eq "$linker" bfd "$a: recorded as bfd"
done
build x86_64 1 no
assert_contains "$args" "LD=ld.lld" "x86_64: LLD"
assert_not_contains "$args" "OBJCOPY=" "x86_64: default objcopy"
assert_eq "$linker" lld "x86_64: recorded as lld"

# report CONFIGS ARCHS → $line; the build dir holds other builds as well
report() {
    setup_data_repo
    BUILD_DIR="$T/rb" CONFIGS="$1" ARCHS="$2" BUILD_ONLY_CONFIGS=randconfig LABEL=mainline GCC=gcc \
        TIMEOUT=360 RUN_STAMP=2026-01-01T10:00:00Z "$REPO/lib/report.sh" >/dev/null 2>&1 || true
    line=$(grep -h '^Linker:' "$DATA_REPO"/reports/*/summary.txt | sed 's/  */ /g' | sort -u || true)
}
status() { mkdir -p "$T/rb/$1"; printf 'STATUS=PASS\n%s' "${2:+LINKER=$2$'\n'}" > "$T/rb/$1/build.status"; touch "$T/rb/$1/.config" "$T/rb/$1/build.log"; }

begin_test "the report names the linker of its own builds"
status defconfig-x86_64 lld; status tinyconfig-riscv bfd; status tinyconfig-arm64 lld; status zconfig-x86_64
report tinyconfig riscv;         assert_eq "$line" "Linker: bfd" "not the one of another build"
report "defconfig" x86_64;       assert_eq "$line" "Linker: lld" "lld"
report tinyconfig "riscv arm64"; assert_eq "$line" "Linker: bfd, lld" "both when mixed"
report zconfig x86_64;           assert_eq "$line" "Linker: ?" "unknown when not recorded"

finish
