#!/bin/bash
# KT-013: make bootstrap can be repeated at any time. It installs only what is missing,
# never removes the cross-compilers, never changes packages during a kernel build, and
# leaves no root-owned files in the clone. Package tools are replaced by fakes.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

tmpdir; T="$_LAST_TMPDIR"; mkdir -p "$T/bin" "$T/clone"

fake() { printf '#!/bin/bash\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
# shellcheck disable=SC2016  # expanded inside the fakes
{
    fake dpkg-query 'p=${*: -1}; grep -qx "$p" "$T/installed" || exit 1
[[ $3 == *Status* ]] && printf installed || cat "$T/version-$p" 2>/dev/null || printf 1.0'
    fake apt-cache 'case $1 in
depends) [[ -e $T/nolists ]] || printf "gcc-multilib\n  Depends: cpp\n  Depends: gcc-12-multilib\n  Conflicts: gcc-12-aarch64-linux-gnu\n" ;;
madison) [[ $2 == qemu-system-misc ]] && echo "$2 | 1:10.0~bpo12+1 | backports" ;;
esac; exit 0'
    fake apt-get 'echo "apt-get $*" >> "$T/log"; [[ $1 != update ]] || rm -f "$T/nolists"'
    fake apt-mark 'echo "apt-mark $*" >> "$T/log"'
    fake dpkg 'echo i386'
    fake pacman '[[ $1 == -T ]] && { [[ ! -s $T/pacmissing ]] || { cat "$T/pacmissing"; exit 127; }; exit 0; }; echo "pacman $*" >> "$T/log"'
    fake pgrep '[[ -e $T/building ]]'
    fake id '[[ -e $T/root ]] && echo 0 || echo 1000'
    fake stat 'case $2 in %u) echo 1000 ;; %U) echo kt ;; %U:%G) echo kt:kt ;; %u:%g) echo 1000:1000 ;; esac'
    fake getent 'echo "kt:x:1000:1000::/home/kt:/bin/sh"'
    fake find 'echo "find $*" >> "$T/log"'
    fake runuser 'echo "runuser $*" >> "$T/log"'
}
export T

# Runs one helper with the fakes; output in $out, status in $rc, commands in $log.
run() {
    : > "$T/log"; rc=0
    out=$(PATH="$T/bin:$PATH" HOME=/root bash -c '
        set -euo pipefail
        . "$1/lib/common.sh"; . "$1/lib/bootstrap-lib.sh"
        SUDO=""; HARNESS_DIR="$2"; shift 2; "$@"' _ "$REPO" "$T/clone" "$@" 2>&1) || rc=$?
    log=$(<"$T/log")
}
reset() { rm -f "$T"/{nolists,building,root,pacmissing,installed}; touch "$T/installed"; }
all_installed() { run apt_packages; printf '%s\n' "$out" > "$T/installed"; }
without() { sed -i "/^$1\$/d" "$T/installed"; }

begin_test "nothing missing: no package is touched"
reset; all_installed; run apt_install_missing
assert_eq "$rc" 0 "succeeds"
assert_not_contains "$log" "apt-get" "apt-get is not called"
assert_contains "$log" "apt-mark manual" "packages are kept from autoremove"

begin_test "gcc-multilib is never installed: it removes the cross-compilers"
reset; run apt_install_missing
assert_contains "$log" " gcc-12-multilib " "installs the versioned package"
assert_not_contains "$log" " gcc-multilib" "not the conflicting one"
assert_contains "$log" " gcc-aarch64-linux-gnu gcc-riscv64-linux-gnu " "cross-compilers in the same step"
assert_contains "$log" "--no-remove" "apt may not remove anything"
assert_contains "$log" " curl ca-certificates " "what the BusyBox download needs"

begin_test "fresh system: package name is looked up after apt-get update"
reset; touch "$T/nolists"; run apt_install_missing
assert_contains "$log" " gcc-12-multilib " "versioned package found"
assert_not_contains "$log" " gcc-multilib" "no fallback to the conflicting one"

begin_test "only the missing package is installed"
reset; all_installed; without lzop; run apt_install_missing
assert_contains "$log" "install -y --no-remove --no-upgrade lzop" "installs lzop"
assert_not_contains "$(grep install <<<"$log")" "gcc" "leaves the compilers alone"

begin_test "a host with gcc-multilib and without cross-compilers is repaired"
reset; all_installed; without gcc-aarch64-linux-gnu; echo gcc-multilib >> "$T/installed"; run apt_install_missing
assert_contains "$log" "apt-get remove -y gcc-multilib" "conflicting package is removed"
assert_contains "$log" "gcc-aarch64-linux-gnu" "cross-compiler is installed"

begin_test "no package changes during a kernel build"
reset; all_installed; without lzop; touch "$T/building"; run apt_install_missing
assert_ne "$rc" 0 "stops"
assert_contains "$out" "kernel build is running" "says why"
assert_contains "$out" "lzop" "names the package"
assert_eq "$log" "" "changes nothing"
reset; all_installed; touch "$T/building"; run apt_install_missing
assert_eq "$rc" 0 "nothing missing: a running build is no problem"

begin_test "backports only when available and not installed yet"
reset; all_installed; run apt_backports_wanted dwarves qemu-system-misc
assert_eq "$out" "qemu-system-misc" "only the package that has a backport"
echo '1:10.0~bpo12+1' > "$T/version-qemu-system-misc"; run apt_backports_wanted dwarves qemu-system-misc
assert_eq "$out" "" "nothing once it is installed"

begin_test "Arch: same rules"
reset; run pacman_install_missing gcc-multilib lzop
assert_eq "$log" "" "nothing missing: pacman -S is not called"
echo lzop > "$T/pacmissing"; run pacman_install_missing gcc-multilib lzop
assert_contains "$log" "pacman -S --needed --noconfirm lzop" "installs only lzop"
touch "$T/building"; run pacman_install_missing gcc-multilib lzop
assert_ne "$rc" 0 "stops during a build"

begin_test "root gives files back to the owner of the clone"
reset; touch "$T/root"; run restore_owner
assert_contains "$log" "find $T/clone -xdev -uid 0 -exec chown -h 1000:1000" "root-owned files are handed over"
run resolve_data_repo /root/git/kernel-test-data
assert_eq "$out" "/home/kt/git/kernel-test-data" "data repo goes to the owner's home, not /root"
run resolve_data_repo /srv/data
assert_eq "$out" "/srv/data" "an explicit path is kept"
run as_owner git status
assert_contains "$log" "runuser -u kt -- env HOME=/home/kt git status" "git runs as the owner"

begin_test "a normal user: nothing to hand over"
reset; run restore_owner
assert_eq "$log" "" "no chown"
run resolve_data_repo /root/git/x
assert_eq "$out" "/root/git/x" "path unchanged"

begin_test "data repo: its secret-scan hook is turned on"
export GIT_CONFIG_GLOBAL=/dev/null    # run sets HOME=/root, whose git config is not readable
reset; d="$T/data"; git init -q "$d"
run activate_data_hooks "$d"
assert_eq "$rc" 0 "a data repo without hooks does not stop bootstrap"
assert_contains "$out" "not scanned" "but it is reported"
assert_eq "$(git -C "$d" config --local core.hooksPath || true)" "" "and nothing is set"
mkdir "$d/.githooks"; run activate_data_hooks "$d"
assert_eq "$rc" 0 "succeeds, with or without gitleaks"
assert_eq "$(git -C "$d" config --local core.hooksPath || true)" ".githooks" "hooks are active"
touch "$T/root"; run activate_data_hooks "$d"
assert_contains "$log" "runuser -u kt -- env HOME=/home/kt git -C $d config" "root sets it as the owner"

begin_test "bootstrap.sh uses the helpers"
b=$(<"$REPO/lib/bootstrap.sh")
# shellcheck disable=SC2016  # literal text
assert_contains "$(sed -n '/^setup_data_repo()/,/^}/p' <<< "$b")" 'activate_data_hooks "$repo"' "data repo hooks are turned on"
assert_contains "$b" "trap restore_owner EXIT" "ownership is restored on failure too"
assert_not_contains "$(grep 'apt-get install' "$REPO/lib/bootstrap.sh" | grep -v warn | grep -v -- --no-remove || true)" "apt-get" "every apt install has --no-remove"

finish
