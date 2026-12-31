#!/bin/bash
# Install all dependencies required to run the kernel-test harness.
# Detects the distribution and uses the appropriate package manager.
# Safe to run again: installs only what is missing, and never during a kernel build.
# Safe to run as root (e.g. Ansible) or as a regular user (uses sudo when needed);
# files that root creates in the clone are given back to the clone's owner.
# Usage: make bootstrap
set -euo pipefail
. "$(dirname "$0")/common.sh"
. "$(dirname "$0")/bootstrap-lib.sh"

HARNESS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ARCH="${1:?usage: bootstrap.sh <archs> <data_repo>}"
DATA_REPO="${2:?usage: bootstrap.sh <archs> <data_repo>}"

# ── Root vs sudo ──────────────────────────────────────────────────────────────
# Ansible or other root-context runners have EUID=0; regular users need sudo.
if [[ $EUID -eq 0 ]]; then
    SUDO=""
else
    SUDO="sudo"
fi

# On every exit, so that a failed bootstrap leaves no root-owned files either.
trap restore_owner EXIT

# ── Distro / package-manager detection ───────────────────────────────────────

detect_pm() {
    if   command -v pacman  &>/dev/null; then echo pacman
    elif command -v apt-get &>/dev/null; then echo apt
    elif command -v dnf     &>/dev/null; then echo dnf
    elif command -v zypper  &>/dev/null; then echo zypper
    else echo unknown
    fi
}

PM=$(detect_pm)
info "Detected package manager: $PM"

# ── Install packages ──────────────────────────────────────────────────────────

install_packages() {
    case "$PM" in

        pacman)
            pacman_install_missing \
                gcc-multilib aarch64-linux-gnu-gcc riscv64-linux-gnu-gcc make ccache \
                clang lld llvm musl \
                qemu-system-x86 qemu-system-aarch64 qemu-system-riscv \
                cpio git lzop curl \
                bc flex bison libelf pahole \
                shellcheck valgrind socat
            ;;

        apt)
            # Detect Debian codename for backports source entry.
            CODENAME=$(. /etc/os-release 2>/dev/null && echo "${VERSION_CODENAME:-}" || echo "")

            # Add ${CODENAME}-backports for dwarves ≥1.25
            # (bookworm ships 1.24; kernels ≥6.0 need ≥1.25 for BTF generation).
            # Pin at priority 100 (below main's 500) so apt NEVER auto-selects
            # backports packages — without the pin, apt may try to upgrade
            # gcc-aarch64-linux-gnu to a backports version whose deps are
            # not satisfiable from main, causing the whole install to fail.
            if [[ -n $CODENAME ]]; then
                BACKPORTS_FILE="/etc/apt/sources.list.d/${CODENAME}-backports.list"
                if [[ ! -f $BACKPORTS_FILE ]]; then
                    info "Adding ${CODENAME}-backports (dwarves ≥1.25)..."
                    echo "deb http://deb.debian.org/debian ${CODENAME}-backports main" | \
                        $SUDO tee "$BACKPORTS_FILE" > /dev/null
                    printf 'Package: *\nPin: release a=%s-backports\nPin-Priority: 100\n' \
                        "$CODENAME" | \
                        $SUDO tee "/etc/apt/preferences.d/${CODENAME}-backports-pin" > /dev/null
                fi
            fi

            apt_install_missing

            # Newer versions from backports, where they exist:
            # dwarves: bookworm ships 1.24; ≥1.25 needed for BTF on kernels ≥6.0.
            # qemu-system-misc: bookworm QEMU 7.2 does not emulate the riscv64
            # B-extension (zba/zbb/zbs), causing SIGILL in init; ≥8.x does.
            local -a backports
            mapfile -t backports < <(apt_backports_wanted dwarves qemu-system-misc)
            if [[ ${#backports[@]} -gt 0 ]]; then
                refuse_during_build "${backports[*]}"
                $SUDO apt-get install -y --no-remove -t "${CODENAME}-backports" "${backports[@]}" || \
                    warn "Could not upgrade from backports — BTF and/or riscv64 QEMU may not work correctly"
            fi

            # musl-tools only provides musl-gcc on Debian/Ubuntu; musl-clang does not
            # exist as a package. On Arch the musl package provides both.
            # Create a thin wrapper that adds musl headers to the front of the search
            # path and redirects startup files and the static libc to the musl dirs:
            #   -isystem /usr/include/x86_64-linux-musl   musl C headers (before glibc)
            #   -B/-L   /usr/lib/x86_64-linux-musl        startup files + libc.a
            # We do NOT use -nostdinc because the kernel UAPI headers
            # (<linux/perf_event.h> etc.) live in /usr/include/linux/ alongside the
            # glibc headers; we still need them reachable. The -isystem ordering
            # ensures musl's stdio.h/stdlib.h/… are found before glibc's copies.
            if ! command -v musl-clang &>/dev/null; then
                if [[ -d /usr/include/x86_64-linux-musl && -d /usr/lib/x86_64-linux-musl ]]; then
                    info "Creating /usr/local/bin/musl-clang (not provided by musl-tools)"
                    $SUDO tee /usr/local/bin/musl-clang > /dev/null << 'MUSL_CLANG_WRAPPER'
#!/bin/sh
exec clang \
    --target=x86_64-unknown-linux-musl \
    -isystem /usr/include/x86_64-linux-musl \
    -B/usr/lib/x86_64-linux-musl \
    -L/usr/lib/x86_64-linux-musl \
    -static-libgcc \
    "$@"
MUSL_CLANG_WRAPPER
                    $SUDO chmod +x /usr/local/bin/musl-clang
                else
                    warn "musl headers not found in /usr/include/x86_64-linux-musl — musl-clang wrapper skipped"
                    warn "On Debian: sudo apt-get install musl-tools; then re-run make bootstrap"
                fi
            fi
            ;;

        dnf)
            $SUDO dnf install -y \
                gcc gcc-multilib gcc-aarch64-linux-gnu make ccache \
                clang lld llvm \
                qemu-system-x86 qemu-system-aarch64 \
                cpio git lzop curl \
                bc flex bison elfutils-libelf-devel dwarves \
                ShellCheck valgrind socat glibc-debuginfo
            ;;

        zypper)
            $SUDO zypper install -y \
                gcc gcc-multilib cross-aarch64-linux-gnu-gcc make ccache \
                clang lld llvm \
                qemu-x86 qemu-arm \
                cpio git lzop curl \
                bc flex bison libelf-devel dwarves \
                ShellCheck valgrind socat glibc-debuginfo
            ;;

        unknown)
            die "No supported package manager found. Install packages manually — see README.md."
            ;;
    esac
}

info "Installing packages..."
install_packages

# ── BusyBox: pinned static binary for each arch ──────────────────────────────

# shellcheck disable=SC2086  # ARCH is a word list
CACHE_DIR=${CACHE_DIR:-cache} lib/download-busybox.sh $ARCH

# ── Namespace test binaries ───────────────────────────────────────────────────
# Build the ns-* static C binaries for all 4 arches.
# These are injected into the initramfs at usr/bin/ns-* so the VM tests can
# exercise namespace regression paths that shell tools cannot cover directly.

NS_DIR="$(cd "$(dirname "$0")/../tests/ns" && pwd)"
if [[ -d $NS_DIR ]]; then
    info "Building namespace test binaries (tests/ns/)..."
    if make -C "$NS_DIR" all; then
        info "Namespace test binaries built OK"
    else
        warn "Namespace test binaries build failed — ns-* tests will skip in the VM"
    fi
else
    warn "tests/ns/ not found — namespace test binaries will not be available"
fi

# ── perf-event binary ─────────────────────────────────────────────────────────
# Build the perf-event static C binary for all 4 arches.
# Injected into the initramfs at usr/bin/perf-event for 400_perf-events.sh.

PERF_DIR="$(cd "$(dirname "$0")/../tests/programs/perf-event" && pwd)"
if [[ -d $PERF_DIR ]]; then
    info "Building perf-event binary (tests/programs/perf-event/)..."
    if make -C "$PERF_DIR" all; then
        info "perf-event binary built OK"
    else
        warn "perf-event binary build failed — 400_perf-events will skip in the VM"
    fi
else
    warn "tests/programs/perf-event/ not found — 400_perf-events will skip in the VM"
fi

# ── arena-test binary ─────────────────────────────────────────────────────────
# Build the arena-test static C binary for all 4 arches.
# Injected into the initramfs at usr/bin/arena-test for 410_arena-memory.sh.

ARENA_DIR="$(cd "$(dirname "$0")/../tests/programs/arena-test" && pwd)"
if [[ -d $ARENA_DIR ]]; then
    info "Building arena-test binary (tests/programs/arena-test/)..."
    if make -C "$ARENA_DIR" all; then
        info "arena-test binary built OK"
    else
        warn "arena-test binary build failed — 410_arena-memory will skip in the VM"
    fi
else
    warn "tests/programs/arena-test/ not found — 410_arena-memory will skip in the VM"
fi

# ── syscall-tests binary ──────────────────────────────────────────────────────
# Build the syscall-tests static C binary for all 4 arches.
# Injected into the initramfs at usr/bin/syscall-tests for 420_–470_ test scripts.

SYSCALL_DIR="$(cd "$(dirname "$0")/../tests/programs/syscall-tests" && pwd)"
if [[ -d $SYSCALL_DIR ]]; then
    info "Building syscall-tests binary (tests/programs/syscall-tests/)..."
    if make -C "$SYSCALL_DIR" all; then
        info "syscall-tests binary built OK"
    else
        warn "syscall-tests binary build failed — 420_–470_ tests will skip in the VM"
    fi
else
    warn "tests/programs/syscall-tests/ not found — 420_–470_ tests will skip in the VM"
fi

# ── focus-tests binary ────────────────────────────────────────────────────────
# Injected as usr/bin/focus-tests for 510_–550_ in the focus profile (KT-020).

FOCUS_DIR="$(cd "$(dirname "$0")/../tests/programs/focus-tests" && pwd)"
if make -C "$FOCUS_DIR" all; then
    info "focus-tests binary built OK"
else
    warn "focus-tests binary build failed — 510_–550_ tests will skip in the VM"
fi

# ── snapshot binary ───────────────────────────────────────────────────────────
# Build the snapshot static C binary for all 4 arches.
# Injected into the initramfs at usr/bin/snapshot; /init runs it at boot.

SNAPSHOT_DIR="$(cd "$(dirname "$0")/../tests/programs/snapshot" && pwd)"
if [[ -d $SNAPSHOT_DIR ]]; then
    info "Building snapshot binary (tests/programs/snapshot/)..."
    if make -C "$SNAPSHOT_DIR" all; then
        info "snapshot binary built OK"
    else
        warn "snapshot binary build failed — 480_snapshot will skip in the VM"
    fi
else
    warn "tests/programs/snapshot/ not found — 480_snapshot will skip in the VM"
fi

# Build the host-side serial-capture binary.
# Used by lib/board.sh for robust UART capture in Phase 6+ (not injected into initramfs).

SC_DIR="$(cd "$(dirname "$0")/../tests/programs/serial-capture" && pwd)"
if [[ -d $SC_DIR ]]; then
    info "Building serial-capture binary (tests/programs/serial-capture/)..."
    if make -C "$SC_DIR" all; then
        info "serial-capture binary built OK (used by make board / make board-smoke)"
    else
        warn "serial-capture binary build failed — lib/board.sh will fall back to Bash capture"
    fi
else
    warn "tests/programs/serial-capture/ not found"
fi

# ── KVM access ────────────────────────────────────────────────────────────────

setup_kvm() {
    if [[ ! -e /dev/kvm ]]; then
        warn "/dev/kvm not found — hardware virtualisation may be disabled in BIOS/UEFI"
        warn "Tests will run in TCG (software) mode — expect 5–10× slower boot"
        return
    fi

    # Running as root: /dev/kvm is accessible directly; no group setup needed.
    if [[ $EUID -eq 0 ]]; then
        info "Running as root — /dev/kvm accessible, skipping kvm group setup"
        return
    fi

    if grep -qw kvm < <(groups); then
        info "User '$USER' is already in the kvm group"
    else
        info "Adding '$USER' to the kvm group..."
        $SUDO usermod -aG kvm "$USER"
        warn "Group change takes effect on next login. To apply now without logout:"
        warn "  newgrp kvm"
    fi
}

setup_kvm

# ── gcc -m32 sanity check (i386 kernel builds) ───────────────────────────────

if printf 'int main(){}' | gcc -m32 -x c - -o /dev/null 2>/dev/null; then
    info "gcc -m32: OK (i386 kernel builds supported)"
else
    warn "gcc -m32 failed — i386 kernel builds will not work"
    warn "On Arch:   sudo pacman -S gcc-multilib lib32-glibc"
    warn "On Debian: re-run make bootstrap (gcc-multilib would remove the cross-compilers)"
    warn "Continuing with x86_64 only: make ARCHS=x86_64"
fi

# ── aarch64-linux-gnu-gcc sanity check (arm64 kernel builds) ─────────────────

if command -v aarch64-linux-gnu-gcc &>/dev/null; then
    info "aarch64-linux-gnu-gcc: OK (arm64 cross-compilation supported)"
else
    warn "aarch64-linux-gnu-gcc not found — arm64 kernel builds will not work"
    warn "arm64 is in the default ARCHS — exclude it with ARCHS=\"x86_64 i386 riscv\" or install aarch64-linux-gnu-gcc"
fi

# ── riscv64-linux-gnu-gcc sanity check (riscv kernel builds) ─────────────────

if command -v riscv64-linux-gnu-gcc &>/dev/null; then
    info "riscv64-linux-gnu-gcc: OK (riscv cross-compilation supported)"
else
    warn "riscv64-linux-gnu-gcc not found — riscv kernel builds will not work"
    warn "riscv is in the default ARCHS — exclude it with ARCHS=\"x86_64 i386 arm64\" or install riscv64-linux-gnu-gcc"
fi

# ── clang/LLVM sanity check (make verify-patch COMPILER=clang|both) ──────────
# clang=compiler, ld.lld=linker (lld pkg), llvm-ar/llvm-nm/...=tools (llvm pkg).
# All three packages are needed; clang does not pull in llvm-ar on any distro.

if command -v clang &>/dev/null; then
    info "clang: OK ($(clang --version 2>&1 | head -1))"
else
    warn "clang not found — make verify-patch COMPILER=clang will not work"
    warn "On Arch:   sudo pacman -S clang lld llvm"
    warn "On Debian: sudo apt-get install clang lld llvm"
fi

if command -v llvm-ar &>/dev/null; then
    info "llvm-ar: OK (kernel LLVM=1 toolchain complete)"
else
    warn "llvm-ar not found — kernel LLVM=1 builds will fail even if clang is present"
    warn "On Arch:   sudo pacman -S llvm"
    warn "On Debian: sudo apt-get install llvm"
fi

# ── musl sanity check (serial-capture dual-compiler build) ───────────────────
# musl-gcc and musl-clang are both required; musl-clang is the shipped binary.

if command -v musl-gcc &>/dev/null && command -v musl-clang &>/dev/null; then
    info "musl-gcc + musl-clang: OK (serial-capture dual-compiler build ready)"
else
    warn "musl-gcc or musl-clang not found — serial-capture build will fail"
    warn "On Arch:   sudo pacman -S musl"
    warn "On Debian: sudo apt-get install musl-tools"
fi

# ── pahole version check (BTF/debug info for kernels ≥6.0) ───────────────────

check_pahole_version() {
    if ! command -v pahole &>/dev/null; then
        warn "pahole not found — BTF/debug info will be unavailable for recent kernels"
        return
    fi
    local ver major minor
    ver=$(pahole --version 2>&1 | grep -oE '[0-9]+\.[0-9]+' | head -1 || echo "0.0")
    major=${ver%%.*}
    minor=${ver##*.}
    if [[ $major -lt 1 ]] || { [[ $major -eq 1 ]] && [[ $minor -lt 25 ]]; }; then
        warn "pahole ${ver} detected — ≥1.25 required for BTF in kernels ≥6.0"
        warn "On Debian: sudo apt-get install -t bookworm-backports dwarves"
    else
        info "pahole ${ver}: OK (BTF generation supported)"
    fi
}

check_pahole_version

# ── Verify all required tools are present ────────────────────────────────────
# Core tools always checked; arch-specific QEMU binaries and cross-compilers
# gated on the ARCHS passed to bootstrap so a partial-arch setup is valid.

REQUIRED=(gcc make ccache cpio git bc flex bison lzop clang llvm-ar musl-gcc musl-clang)
for a in ${ARCH}; do
    case "$a" in
        x86_64) REQUIRED+=(qemu-system-x86_64) ;;
        i386)   REQUIRED+=(qemu-system-i386) ;;
        arm64)  REQUIRED+=(qemu-system-aarch64 aarch64-linux-gnu-gcc) ;;
        riscv)  REQUIRED+=(qemu-system-riscv64 riscv64-linux-gnu-gcc) ;;
    esac
done

missing=0
info "Checking required tools (ARCHS: ${ARCH}):"
for cmd in "${REQUIRED[@]}"; do
    path=$(command -v "$cmd" 2>/dev/null || true)
    if [[ -n $path ]]; then
        printf '  %-32s %s\n' "$cmd" "$path"
    else
        printf '  %-32s MISSING\n' "$cmd"
        missing=$((missing + 1))
    fi
done

echo ""

if [[ $missing -gt 0 ]]; then
    die "$missing required tool(s) still missing after bootstrap — see warnings above"
fi

# ── Git hooks ────────────────────────────────────────────────────────────────

setup_hooks() {
    local hooks_dir="$REPO_ROOT/.githooks"
    if [[ -d $hooks_dir ]]; then
        as_owner git -C "$REPO_ROOT" config core.hooksPath .githooks
        info "Git hooks activated (core.hooksPath = .githooks)"
    else
        warn ".githooks/ not found — skipping hook setup"
    fi
}

REPO_ROOT=$(as_owner git -C "$HARNESS_DIR" rev-parse --show-toplevel 2>/dev/null || true)
if [[ -n $REPO_ROOT ]]; then setup_hooks; else warn "Not inside a git repo — skipping hook setup"; fi

# ── Data repository ───────────────────────────────────────────────────────────

setup_data_repo() {
    local repo="$1"
    if [[ ! -d "$repo" ]]; then
        info "Cloning kernel-test-data → $repo"
        as_owner git clone https://github.com/bboortz/kernel-test-data.git "$repo"
    elif root_for_other; then
        info "kernel-test-data ($repo) is there; its owner updates it"
    else
        info "Updating kernel-test-data ($repo)"
        git -C "$repo" pull --rebase
    fi
    activate_data_hooks "$repo"
}

setup_data_repo "$(resolve_data_repo "$DATA_REPO")"

# ── Done ─────────────────────────────────────────────────────────────────────

info "Bootstrap complete."
info "To rebuild C test binaries without reinstalling system packages: make programs"
printf '\n'
printf 'Suggested next steps:\n'
printf '\n'
printf '  # Clone the upstream kernel tree (skip if you already have one)\n'
printf '  git clone --depth=1 \\\n'
printf '    https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git \\\n'
printf '    ~/git/linux\n'
printf '\n'
printf '  # Quick single-config smoke test\n'
printf '  make build initramfs test report \\\n'
printf '    KERNEL_TREE=~/git/linux CONFIGS=defconfig ARCHS=x86_64\n'
printf '\n'
printf '  # Full pipeline\n'
printf '  make KERNEL_TREE=~/git/linux\n'
