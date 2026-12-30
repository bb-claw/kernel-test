#!/bin/bash
# Helpers for lib/bootstrap.sh: package installs that are safe to repeat, and file
# ownership when bootstrap runs as root (sudo, Ansible). Sourced after common.sh.
# Needs: SUDO (empty or "sudo"), HARNESS_DIR (root of this clone).

# ── Packages ──────────────────────────────────────────────────────────────────

# A compiler that changes or disappears during a build fails that build with
# "Could not find compiler", which looks like a kernel problem in the report.
refuse_during_build() {
    pgrep -f 'lib/build\.sh' >/dev/null || return 0
    die "A kernel build is running and packages have to change ($*). Run make bootstrap again when it has finished."
}

# Prints the packages that are not installed.
apt_missing() {
    local p
    for p in "$@"; do
        [[ $(dpkg-query -W -f '${db:Status-Status}' "$p" 2>/dev/null) == installed ]] || echo "$p"
    done
}

# 32-bit support without the "gcc-multilib" package: Debian lets that one conflict with
# every cross-compiler, so installing it removes gcc-aarch64-linux-gnu and
# gcc-riscv64-linux-gnu. The gcc-<N>-multilib it depends on does the work, without conflict.
apt_multilib_pkg() {
    apt-cache depends gcc-multilib 2>/dev/null \
        | sed -n 's/.*Depends: \(gcc-[0-9][0-9]*-multilib\)$/\1/p'
}

apt_packages() {
    local multilib
    multilib=$(apt_multilib_pkg)
    # linux-libc-dev:i386 has asm/errno.h for gcc -m32. qemu-system-misc has riscv64.
    # libc6-dev-*-cross are only Recommends of the cross-compilers; without them
    # any -static cross build fails with "asm/errno.h: No such file or directory".
    printf '%s\n' \
        gcc "${multilib:-gcc-multilib}" linux-libc-dev:i386 make ccache \
        gcc-aarch64-linux-gnu gcc-riscv64-linux-gnu \
        libc6-dev-arm64-cross libc6-dev-riscv64-cross \
        clang lld llvm musl-tools \
        qemu-system-x86 qemu-system-arm qemu-system-misc \
        cpio git lzop libssl-dev curl ca-certificates \
        bc flex bison libelf-dev libdw-dev pkg-config dwarves \
        python3 python3-dev libtraceevent-dev \
        shellcheck socat valgrind procps
}

# Prints those of the given packages that have a backport which is not installed yet.
apt_backports_wanted() {
    local p
    for p in "$@"; do
        [[ $(dpkg-query -W -f '${Version}' "$p" 2>/dev/null) == *~bpo* ]] && continue
        [[ $(apt-cache madison "$p" 2>/dev/null) == *~bpo* ]] && echo "$p"
    done
    return 0
}

# Installs only what is missing. --no-remove: apt stops instead of removing a package.
apt_install_missing() {
    local -a pkgs missing
    mapfile -t pkgs < <(apt_packages)
    mapfile -t missing < <(apt_missing "${pkgs[@]}")
    if [[ ${#missing[@]} -gt 0 ]]; then
        refuse_during_build "${missing[*]}"
        if ! grep -q i386 < <(dpkg --print-foreign-architectures); then
            info "Adding i386 dpkg architecture for gcc -m32 support"
            $SUDO dpkg --add-architecture i386
        fi
        $SUDO apt-get update -qq
        # The name of the multilib package is only known once the package lists are there.
        mapfile -t pkgs < <(apt_packages)
        mapfile -t missing < <(apt_missing "${pkgs[@]}")
    fi
    if [[ ${#missing[@]} -gt 0 ]]; then
        info "Installing: ${missing[*]}"
        if [[ -n $(apt_multilib_pkg) && -z $(apt_missing gcc-multilib) ]]; then
            info "Replacing gcc-multilib with $(apt_multilib_pkg): it conflicts with the cross-compilers"
            $SUDO apt-get remove -y gcc-multilib
        fi
        $SUDO apt-get install -y --no-remove --no-upgrade "${missing[@]}"
    else
        info "All packages are already installed"
    fi
    # Some came in as dependencies; keep "apt autoremove" away from them.
    $SUDO apt-mark manual "${pkgs[@]}" >/dev/null
}

# gcc-multilib replaces gcc on Arch and adds 32-bit support for i386 kernel builds.
pacman_install_missing() {
    local -a missing
    mapfile -t missing < <(pacman -T "$@" || true)
    if [[ ${#missing[@]} -eq 0 ]]; then
        info "All packages are already installed"
        return 0
    fi
    refuse_during_build "${missing[*]}"
    info "Installing: ${missing[*]}"
    $SUDO pacman -S --needed --noconfirm "${missing[@]}"
}

# ── Ownership ─────────────────────────────────────────────────────────────────

# True when root works in a clone that belongs to somebody else.
root_for_other() { [[ $(id -u) -eq 0 && $(stat -c %u "$HARNESS_DIR") -ne 0 ]]; }

harness_owner_home() { getent passwd "$(stat -c %u "$HARNESS_DIR")" | cut -d: -f6; }

# Runs a command as the owner of the clone.
as_owner() {
    if root_for_other; then
        runuser -u "$(stat -c %U "$HARNESS_DIR")" -- env HOME="$(harness_owner_home)" "$@"
    else
        "$@"
    fi
}

# $(HOME) is /root under sudo and Ansible; the data repo belongs to the clone's owner.
resolve_data_repo() {
    if root_for_other && [[ $1 == "$HOME"/* ]]; then
        printf '%s%s\n' "$(harness_owner_home)" "${1#"$HOME"}"
    else
        printf '%s\n' "$1"
    fi
}

# Turns on the data repo's own hooks: its pre-push scans for secrets, and no PR check does.
activate_data_hooks() {
    if [[ ! -d $1/.githooks ]]; then
        warn "data repo: no .githooks/ in $1, so pushes are not scanned for secrets"
        return 0
    fi
    as_owner git -C "$1" config core.hooksPath .githooks
    info "data repo: git hooks activated"
    command -v gitleaks >/dev/null 2>&1 \
        || warn "data repo: gitleaks not installed, so its hook blocks every push: https://github.com/gitleaks/gitleaks#installing"
}

# Gives root-owned files in the clone back to its owner.
restore_owner() {
    root_for_other || return 0
    info "Giving root-owned files in $HARNESS_DIR back to $(stat -c %U:%G "$HARNESS_DIR")"
    find "$HARNESS_DIR" -xdev -uid 0 -exec chown -h "$(stat -c %u:%g "$HARNESS_DIR")" {} +
}
