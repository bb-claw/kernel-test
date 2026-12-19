#!/bin/bash
# KT-005 — make uninstall / make list-kernels.
#
# CAPs: cap.install.uninstall, cap.install.list-kernels
#
# Every scenario runs lib/uninstall.sh / lib/list-kernels.sh against a fake root
# (KT_UNINSTALL_ROOT) with PATH stubs for sudo, uname, file, pacman, dkms,
# grub-mkconfig and grub-editenv.  Nothing outside the temp dir is touched.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

# ── Stubs ─────────────────────────────────────────────────────────────────────
tmpdir; STUBS="$_LAST_TMPDIR"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$STUBS/$1"; chmod +x "$STUBS/$1"; }
LOG='printf "%s\n" "$(basename "$0") $*" >> "$STUB_LOG"'
stub sudo          "$LOG; exec \"\$@\""
stub uname         "case \$1 in -r) echo \"\$FAKE_UNAME_R\" ;; -m) echo x86_64 ;; *) /usr/bin/uname \"\$@\" ;; esac"
stub file          "f=\${@: -1}; read -r tag kver < \"\$f\" 2>/dev/null || true
[[ \$tag == FAKE-KVER ]] && echo \"Linux kernel x86 boot executable, bzImage, version \$kver (t@t) #1\" || echo data"
stub pacman        "[[ \$1 == -Qqo ]] || exit 2; grep -F \"\$2	\" \"\$FAKE_PACMAN_DB\" | cut -f2 | grep . || { echo \"error: No package owns \$2\" >&2; exit 1; }"
stub dkms          "$LOG; if [[ \$1 == status ]]; then for k in \$FAKE_DKMS_KVERS; do [[ \$k == \"\$3\" ]] && echo \"nvidia/580.82, \$k, x86_64: installed\"; done; fi; exit 0"
stub grub-mkconfig "$LOG"
stub grub-editenv  "[[ -n \${FAKE_SAVED_ENTRY:-} ]] && echo \"saved_entry=\$FAKE_SAVED_ENTRY\"; exit 0"
export PATH="$STUBS:$PATH"

# ── Fixture ───────────────────────────────────────────────────────────────────
new_root() {
    tmpdir; ROOT="$_LAST_TMPDIR"
    mkdir -p "$ROOT/boot/grub" "$ROOT/etc/mkinitcpio.d" "$ROOT/lib/modules" \
             "$ROOT/etc/grub.d" "$ROOT/etc/sysctl.d"
    echo '#!/bin/sh' > "$ROOT/etc/grub.d/06_kernel-test"
    echo 'kernel.sysrq = 1' > "$ROOT/etc/sysctl.d/99-sysrq.conf"
    STUB_LOG="$ROOT/stub.log"; : > "$STUB_LOG"
    FAKE_PACMAN_DB="$ROOT/pacman.db"; : > "$FAKE_PACMAN_DB"
    FAKE_UNAME_R="6.12.122-1-MANJARO"; FAKE_DKMS_KVERS=""; FAKE_SAVED_ENTRY=""
    export KT_UNINSTALL_ROOT="$ROOT" STUB_LOG FAKE_PACMAN_DB FAKE_UNAME_R FAKE_DKMS_KVERS FAKE_SAVED_ENTRY
    export BK_PACMAN=pacman
}

# mk_kt <suffix> <kver> [no-image] [no-modules] [mtime]
mk_kt() {
    local s="$1" k="$2" noimg="${3:-}" nomod="${4:-}"
    cat > "$ROOT/etc/mkinitcpio.d/$s.preset" <<EOF
# mkinitcpio preset for kernel-test '$s'
# Kernel version: $k

ALL_kver="/boot/vmlinuz-$s"
ALL_config="/etc/mkinitcpio.d/$s.conf"

PRESETS=('default')

default_image="/boot/initramfs-$s.img"
EOF
    echo 'MODULES=()' > "$ROOT/etc/mkinitcpio.d/$s.conf"
    if [[ $noimg != no-image ]]; then
        echo "FAKE-KVER $k" > "$ROOT/boot/vmlinuz-$s"
        echo initramfs > "$ROOT/boot/initramfs-$s.img"
        echo map > "$ROOT/boot/System.map-$s"
    fi
    if [[ $nomod != no-modules ]]; then
        mkdir -p "$ROOT/lib/modules/$k/kernel"; echo ko > "$ROOT/lib/modules/$k/kernel/x.ko"
    fi
}
kt() { echo "kt-localconfig-stable-rc-$1-x86_64"; }      # suffix for a version
kv() { echo "$1-localconfig+"; }                          # kver for a version
add_kt() { mk_kt "$(kt "$1")" "$(kv "$1")" "${2:-}" "${3:-}"; }

# mk_distro <preset> <image-suffix> <kver> <pkg>
mk_distro() {
    local p="$1" s="$2" k="$3" pkg="$4"
    printf 'ALL_config="/etc/mkinitcpio.conf"\nALL_kver="/boot/vmlinuz-%s"\nPRESETS=(default)\n' "$s" \
        > "$ROOT/etc/mkinitcpio.d/$p.preset"
    echo "FAKE-KVER $k" > "$ROOT/boot/vmlinuz-$s"
    echo initramfs > "$ROOT/boot/initramfs-$s.img"
    mkdir -p "$ROOT/lib/modules/$k"
    printf '%s\t%s\n%s\t%s-headers\n' "$ROOT/lib/modules/$k" "$pkg" "$ROOT/lib/modules/$k" "$pkg" >> "$FAKE_PACMAN_DB"
}

tree_hash() { (cd "$ROOT" && find boot etc lib -printf '%p %s\n' | sort | sha256sum | cut -c1-16); }
uninstall() { env "$@" bash "$REPO/lib/uninstall.sh" < /dev/null 2>&1; }
gone()   { [[ ! -e $1 ]] && pass "gone: ${1#"$ROOT"}" || fail "still present: ${1#"$ROOT"}"; }
there()  { [[ -e $1 ]] && pass "present: ${1#"$ROOT"}" || fail "missing: ${1#"$ROOT"}"; }
gone_kt()  { local s; s=$(kt "$1"); gone "$ROOT/boot/vmlinuz-$s"; gone "$ROOT/etc/mkinitcpio.d/$s.preset"; gone "$ROOT/lib/modules/$(kv "$1")"; }
there_kt() { local s; s=$(kt "$1"); there "$ROOT/boot/vmlinuz-$s"; there "$ROOT/etc/mkinitcpio.d/$s.preset"; there "$ROOT/lib/modules/$(kv "$1")"; }

# ── S1: single uninstall removes every artefact ──────────────────────────────
begin_test "S1: uninstall BOOT_SUFFIX removes every artefact of one kernel"
new_root
for v in 7.3.1-rc1 7.3.2-rc1 7.3.3-rc1; do add_kt "$v"; done
FAKE_DKMS_KVERS="$(kv 7.3.1-rc1)"; export FAKE_DKMS_KVERS
echo fallback > "$ROOT/boot/initramfs-$(kt 7.3.1-rc1)-fallback.img"
out=$(uninstall BOOT_SUFFIX="$(kt 7.3.1-rc1)" KEEP=2 YES=1) && rc=0 || rc=$?
assert_eq "$rc" 0 "exit 0"
s=$(kt 7.3.1-rc1)
for f in "boot/vmlinuz-$s" "boot/initramfs-$s.img" "boot/initramfs-$s-fallback.img" "boot/System.map-$s" \
         "etc/mkinitcpio.d/$s.preset" "etc/mkinitcpio.d/$s.conf" "lib/modules/$(kv 7.3.1-rc1)"; do
    gone "$ROOT/$f"
done
there_kt 7.3.2-rc1
assert_eq "$(grep -c '^grub-mkconfig' "$STUB_LOG")" 1 "grub-mkconfig ran once"
assert_contains "$(cat "$STUB_LOG")" "dkms remove nvidia/580.82 -k $(kv 7.3.1-rc1)" "dkms remove with module/version"
there "$ROOT/etc/sysctl.d/99-sysrq.conf"

# ── S2: running kernel refused ───────────────────────────────────────────────
begin_test "S2: running kernel is refused"
new_root
for v in 7.3.1-rc1 7.3.2-rc1; do add_kt "$v"; done
FAKE_UNAME_R="$(kv 7.3.1-rc1)"; export FAKE_UNAME_R
before=$(tree_hash)
out=$(uninstall KVER="$(kv 7.3.1-rc1)" KEEP=0 YES=1) && rc=0 || rc=$?
assert_ne "$rc" 0 "exits non-zero"
assert_contains "$out" "running kernel" "says why"
assert_eq "$(tree_hash)" "$before" "nothing removed"

# ── S3: default prune keeps newest 5 incl. running ───────────────────────────
begin_test "S3: default run keeps the newest 5 including the running kernel"
new_root
for n in 1 2 3 4 5 6 7 8; do add_kt "7.3.$n-rc1"; done
FAKE_UNAME_R="$(kv 7.3.2-rc1)"; export FAKE_UNAME_R
out=$(uninstall YES=1) && rc=0 || rc=$?
assert_eq "$rc" 0 "exit 0"
for n in 2 5 6 7 8; do there_kt "7.3.$n-rc1"; done
for n in 1 3 4; do gone_kt "7.3.$n-rc1"; done
assert_eq "$(grep -c '^grub-mkconfig' "$STUB_LOG")" 1 "grub-mkconfig ran once"

begin_test "S3b: rc ordering — 7.3.7 final ranks above 7.3.7-rc2, 7.3.10-rc1 above both"
new_root
for v in 7.3.7-rc1 7.3.7-rc2 7.3.7 7.3.10-rc1; do add_kt "$v"; done
out=$(uninstall KEEP=2 YES=1)
there_kt 7.3.10-rc1; there_kt 7.3.7
gone_kt 7.3.7-rc1; gone_kt 7.3.7-rc2

# ── S4: floor refusal ────────────────────────────────────────────────────────
begin_test "S4: single uninstall is refused below the KEEP floor"
new_root
for n in 1 2 3 4 5; do add_kt "7.3.$n-rc1"; done
before=$(tree_hash)
out=$(uninstall BOOT_SUFFIX="$(kt 7.3.1-rc1)" YES=1) && rc=0 || rc=$?
assert_ne "$rc" 0 "exits non-zero"
assert_contains "$out" "KEEP=4" "names the KEEP= override"
assert_eq "$(tree_hash)" "$before" "nothing removed"

# ── S5: debris ───────────────────────────────────────────────────────────────
begin_test "S5: orphaned + half-removed are listed in DRY_RUN and don't count toward KEEP"
new_root
for n in 1 2 3 4 5; do add_kt "7.3.$n-rc1"; done
add_kt 7.2.9-rc1 no-image          # orphan: preset, no image (modules dir left)
add_kt 7.2.8-rc1 "" no-modules     # half-removed: image, no modules
before=$(tree_hash)
out=$(uninstall DRY_RUN=1)
assert_contains "$out" "REMOVE $(kt 7.2.9-rc1)" "orphan listed"
assert_contains "$out" "orphan" "orphan state shown"
assert_contains "$out" "REMOVE $(kt 7.2.8-rc1)" "half-removed listed"
assert_contains "$out" "half-removed" "half-removed state shown"
assert_eq "$(tree_hash)" "$before" "DRY_RUN deletes nothing"
out=$(uninstall YES=1)
gone "$ROOT/etc/mkinitcpio.d/$(kt 7.2.9-rc1).preset"
gone "$ROOT/lib/modules/$(kv 7.2.9-rc1)"
gone "$ROOT/boot/vmlinuz-$(kt 7.2.8-rc1)"
for n in 1 2 3 4 5; do there_kt "7.3.$n-rc1"; done

# ── S6: distro presets never candidates ──────────────────────────────────────
begin_test "S6: distro presets are never candidates"
new_root
mk_distro linux612 6.12-x86_64 6.12.122-1-MANJARO linux612
cp "$ROOT/etc/mkinitcpio.d/linux612.preset" "$ROOT/etc/mkinitcpio.d/linux515.preset.pacsave"
add_kt 7.3.1-rc1 no-image
out=$(uninstall KEEP=0 YES=1)
assert_not_contains "$out" "linux612" "linux612 not in plan"
assert_not_contains "$out" "linux515" "pacsave not in plan"
there "$ROOT/etc/mkinitcpio.d/linux612.preset"
there "$ROOT/etc/mkinitcpio.d/linux515.preset.pacsave"
there "$ROOT/boot/vmlinuz-6.12-x86_64"
there "$ROOT/lib/modules/6.12.122-1-MANJARO"

# ── S7: shared kver ──────────────────────────────────────────────────────────
begin_test "S7: shared modules dir survives until its last preset goes"
new_root
mk_kt kt-localconfig-mainline-7.3.4-rc1-x86_64  "$(kv 7.3.4-rc1)"
mk_kt kt-localconfig-stable-rc-7.3.4-rc1-x86_64 "$(kv 7.3.4-rc1)"
FAKE_DKMS_KVERS="$(kv 7.3.4-rc1)"; export FAKE_DKMS_KVERS
out=$(uninstall BOOT_SUFFIX=kt-localconfig-mainline-7.3.4-rc1-x86_64 KEEP=1 YES=1)
gone "$ROOT/boot/vmlinuz-kt-localconfig-mainline-7.3.4-rc1-x86_64"
there "$ROOT/lib/modules/$(kv 7.3.4-rc1)"
assert_not_contains "$(cat "$STUB_LOG")" "dkms remove" "dkms kept for the shared kver"

# ── S8: last kernel ──────────────────────────────────────────────────────────
begin_test "S8: last kt kernel removes the GRUB script but keeps sysrq"
new_root
add_kt 7.3.1-rc1
out=$(uninstall KEEP=0 YES=1)
gone_kt 7.3.1-rc1
gone "$ROOT/etc/grub.d/06_kernel-test"
there "$ROOT/etc/sysctl.d/99-sysrq.conf"

begin_test "S8b: GRUB script stays while a kt kernel remains"
new_root
add_kt 7.3.1-rc1; add_kt 7.3.2-rc1
out=$(uninstall KEEP=1 YES=1)
there "$ROOT/etc/grub.d/06_kernel-test"

# ── S9: post-run scan clean ──────────────────────────────────────────────────
begin_test "S9: no debris left after a run"
new_root
for n in 1 2 3; do add_kt "7.3.$n-rc1"; done
add_kt 7.2.9-rc1 no-image; add_kt 7.2.8-rc1 "" no-modules
out=$(uninstall YES=1)
out=$(uninstall DRY_RUN=1)
assert_contains "$out" "Nothing to remove" "second run finds nothing"
for p in "$ROOT"/etc/mkinitcpio.d/*.preset; do
    img=$(grep '^ALL_kver=' "$p" | cut -d'"' -f2)
    k=$(grep '^# Kernel version:' "$p" | cut -d' ' -f4)
    [[ -f $ROOT$img && -d $ROOT/lib/modules/$k ]] && pass "$(basename "$p") intact" \
        || fail "$(basename "$p") is debris"
done

# ── S10: saved_entry warning ─────────────────────────────────────────────────
begin_test "S10: saved_entry pointing at a removed kernel warns, never changes it"
new_root
add_kt 7.3.1-rc1; add_kt 7.3.2-rc1
FAKE_SAVED_ENTRY="kernel-test: $(kt 7.3.1-rc1)"; export FAKE_SAVED_ENTRY
out=$(uninstall KEEP=1 YES=1)
assert_contains "$out" "saved_entry points at removed kernel" "warns"
assert_contains "$out" "grub-set-default" "prints the command"
assert_not_contains "$(cat "$STUB_LOG")" "grub-set-default" "default not changed"

# ── S11: non-tty without YES ─────────────────────────────────────────────────
begin_test "S11: no terminal and no YES=1 behaves as a dry run"
new_root
add_kt 7.3.1-rc1; add_kt 7.3.2-rc1
before=$(tree_hash)
out=$(uninstall KEEP=1)
assert_contains "$out" "treated as DRY_RUN=1" "explains"
assert_eq "$(tree_hash)" "$before" "nothing removed"

# ── S12: legacy name without header ──────────────────────────────────────────
begin_test "S12: kernel-test-like name without header is reported, not removed"
new_root
printf 'ALL_config="/etc/mkinitcpio.conf"\nALL_kver="/boot/vmlinuz-stable-rc-7.2"\n' \
    > "$ROOT/etc/mkinitcpio.d/stable-rc-7.2.preset"
out=$(uninstall KEEP=0 YES=1)
assert_contains "$out" "IGNORE stable-rc-7.2" "reported"
there "$ROOT/etc/mkinitcpio.d/stable-rc-7.2.preset"

begin_test "S12b: legacy preset with own .conf (no header) is kt-owned"
new_root
printf 'ALL_config="/etc/mkinitcpio.d/localconfig.conf"\nALL_kver="/boot/vmlinuz-localconfig"\n' \
    > "$ROOT/etc/mkinitcpio.d/localconfig.preset"
echo x > "$ROOT/etc/mkinitcpio.d/localconfig.conf"
out=$(uninstall KEEP=0 YES=1)
gone "$ROOT/etc/mkinitcpio.d/localconfig.preset"
gone "$ROOT/etc/mkinitcpio.d/localconfig.conf"

# ── S13: leftover modules ────────────────────────────────────────────────────
begin_test "S13: leftover unowned modules removed; pacman-owned and image-referenced kept"
new_root
add_kt 7.3.8-rc1
mk_distro linux73 7.3-x86_64 7.3.9-1-MANJARO linux73
mkdir -p "$ROOT/lib/modules/$(kv 7.3.6-rc1)"                       # leftover
mkdir -p "$ROOT/lib/modules/6.1.100-1-MANJARO"                      # owned, no image
printf '%s\tlinux61\n' "$ROOT/lib/modules/6.1.100-1-MANJARO" >> "$FAKE_PACMAN_DB"
echo "FAKE-KVER 7.0.0-custom" > "$ROOT/boot/vmlinuz-custom"         # hand-installed
mkdir -p "$ROOT/lib/modules/7.0.0-custom"
FAKE_DKMS_KVERS="$(kv 7.3.6-rc1)"; export FAKE_DKMS_KVERS
out=$(uninstall YES=1)
gone  "$ROOT/lib/modules/$(kv 7.3.6-rc1)"
assert_contains "$(cat "$STUB_LOG")" "dkms remove nvidia/580.82 -k $(kv 7.3.6-rc1)" "dkms remove for leftover"
there "$ROOT/lib/modules/7.3.9-1-MANJARO"
there "$ROOT/lib/modules/6.1.100-1-MANJARO"
there "$ROOT/lib/modules/7.0.0-custom"
there_kt 7.3.8-rc1

begin_test "S14: without pacman, leftover modules are listed but never removed"
new_root
add_kt 7.3.8-rc1
mkdir -p "$ROOT/lib/modules/$(kv 7.3.6-rc1)"
out=$(uninstall BK_PACMAN=/nonexistent/pacman YES=1)
assert_contains "$out" "IGNORE (modules only)" "listed"
there "$ROOT/lib/modules/$(kv 7.3.6-rc1)"

# ── S15: list-kernels ────────────────────────────────────────────────────────
begin_test "S15: list-kernels shows every kernel, matches the plan, changes nothing"
new_root
for n in 1 2 3 4 5 6; do add_kt "7.3.$n-rc1"; done
add_kt 7.2.9-rc1 no-image
add_kt 7.2.8-rc1 "" no-modules
mk_distro linux73 7.3-x86_64 7.3.9-1-MANJARO linux73
mkdir -p "$ROOT/lib/modules/$(kv 7.2.1-rc1)"
FAKE_UNAME_R="$(kv 7.3.3-rc1)"; FAKE_SAVED_ENTRY="gnulinux-advanced-x>gnulinux-7.3-x86_64-advanced-x"
export FAKE_UNAME_R FAKE_SAVED_ENTRY
before=$(tree_hash); : > "$STUB_LOG"
list=$(bash "$REPO/lib/list-kernels.sh" 2>&1) && rc=0 || rc=$?
assert_eq "$rc" 0 "exit 0"
assert_eq "$(tree_hash)" "$before" "fake root unchanged"
assert_not_contains "$(cat "$STUB_LOG")" "sudo" "never calls sudo"
row() { grep -E "^$1 " <<< "$list" || true; }
assert_contains "$(row linux73)" "linux73" "distro owner from modules dir"
assert_contains "$(row linux73)" ">" "GRUB default marker"
assert_contains "$(row "$(kt 7.3.3-rc1)")" "*" "running marker"
assert_contains "$(row "$(kt 7.3.3-rc1)")" "running" "running state"
assert_contains "$(row "$(kt 7.2.9-rc1)")" "orphan" "orphan state"
assert_contains "$(row "$(kt 7.2.8-rc1)")" "half-removed" "half-removed state"
assert_contains "$(row '\(modules only\)')" "leftover-modules" "leftover modules row"
assert_eq "$(grep -c -- "$(kt 7.3.1-rc1)" <<< "$list")" 1 "each kernel listed once"
# PLAN column == uninstall DRY_RUN plan
list_remove=$(grep -E ' remove$' <<< "$list" | sed 's/(modules only)/(modules_only)/' | cut -d' ' -f1 | sort | paste -sd,)
dry_remove=$(uninstall DRY_RUN=1 | sed 's/(modules only)/(modules_only)/' | grep -oE 'REMOVE [^ ]+' | cut -d' ' -f2 | sort | paste -sd,)
assert_eq "$list_remove" "$dry_remove" "list PLAN equals uninstall DRY_RUN plan"
assert_contains "$list_remove" "$(kt 7.3.1-rc1)" "7.3.1-rc1 beyond KEEP"

# ── Makefile wiring ──────────────────────────────────────────────────────────
begin_test "Makefile: uninstall + list-kernels targets wired"
mk=$(make -C "$REPO" -n uninstall KEEP=3 BOOT_SUFFIX=x 2>&1)
assert_contains "$mk" 'KEEP="3"' "KEEP passed"
assert_contains "$mk" 'BOOT_SUFFIX="x"' "BOOT_SUFFIX passed"
assert_contains "$mk" "lib/uninstall.sh" "runs lib/uninstall.sh"
assert_contains "$(make -C "$REPO" -n list-kernels 2>&1)" "lib/list-kernels.sh" "list-kernels runs lib/list-kernels.sh"
assert_contains "$(grep '^KEEP' "$REPO/Makefile")" "5" "KEEP defaults to 5"

finish
