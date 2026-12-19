#!/bin/bash
# uninstall.sh — remove installed kernel-test kernels completely (KT-005).
#
#   make uninstall [KEEP=5] [DRY_RUN=1] [YES=1]     prune: debris + beyond KEEP + leftover modules
#   make uninstall BOOT_SUFFIX=<suffix> [KEEP=N]    one kernel
#   make uninstall KVER=<uname -r form> [KEEP=N]    one kernel (every suffix with that kver)
#
# KEEP (default 5) counts bootable kernel-test kernels, the running one included.
# The running kernel, distro kernels and pacman-owned module dirs are never
# removed; /etc/sysctl.d/99-sysrq.conf is never removed.  The plan is always
# printed first; a terminal gets a [y/N] prompt (YES=1 skips it); without a
# terminal and without YES=1 the run is a dry run.
set -euo pipefail
LIB_DIR="$(dirname "$0")"
. "$LIB_DIR/common.sh"
# shellcheck source=lib/boot-kernels.sh
. "$LIB_DIR/boot-kernels.sh"

DRY_RUN="${DRY_RUN:-0}"
YES="${YES:-0}"
KEEP="${KEEP:-5}"
[[ $KEEP =~ ^[0-9]+$ ]] || die "KEEP must be a non-negative integer (got '$KEEP')"
[[ $(uname -m) == x86_64 ]] || die "uninstall only supports x86_64 (host architecture)"

bk_discover
if [[ -n ${BOOT_SUFFIX:-} || -n ${KVER:-} ]]; then
    MODE=target
    bk_plan_target || die "$BK_REFUSE"
else
    MODE=prune
    bk_plan_prune
fi

# ── Show the plan ─────────────────────────────────────────────────────────────
n_remove=0
info "Plan ($MODE, KEEP=$KEEP, running $BK_RUNNING):"
while IFS=$'\t' read -r plan name kver state why; do
    case $plan in
        remove) n_remove=$((n_remove + 1)); tag="REMOVE" ;;
        keep)   tag="KEEP  " ;;
        *)      [[ $state == suspect || $state == leftover-modules ]] || continue; tag="IGNORE" ;;
    esac
    info "  $tag $name  [$kver, $state]${why:+  — $why}"
done < <(bk_plan_lines)

if (( n_remove == 0 )); then
    info "Nothing to remove."
    exit 0
fi
if [[ $DRY_RUN == 1 ]]; then
    info "DRY_RUN=1 — nothing removed ($n_remove entr$( ((n_remove == 1)) && echo y || echo ies) planned)."
    exit 0
fi
if [[ $YES != 1 ]]; then
    if [[ -t 0 ]]; then
        read -r -p "Remove $n_remove entr$( ((n_remove == 1)) && echo y || echo ies)? [y/N] " answer
        [[ $answer == [yY] || $answer == [yY][eE][sS] ]] || { info "Aborted — nothing removed."; exit 0; }
    else
        info "No terminal and YES=1 not set — treated as DRY_RUN=1, nothing removed."
        exit 0
    fi
fi

# ── Execute ───────────────────────────────────────────────────────────────────
# Guard every recursive delete: exactly one path component under /lib/modules.
_rm_moddir() {
    local d="$1" base
    base=$(basename "$d")
    [[ $d == "$BK_MODULES/$base" && -n $base && $base != . && $base != .. ]] \
        || die "refusing to remove unexpected modules path: $d"
    info "  rm -rf $d"
    sudo rm -rf --one-file-system -- "$d"
}

_dkms_remove() {
    local kver="$1" line mv
    command -v dkms > /dev/null 2>&1 || return 0
    while IFS= read -r line; do
        [[ -n $line ]] || continue
        # "nvidia/580.82, <kver>, x86_64: installed"  (old: "nvidia, 580, <kver>, ...")
        mv=$(cut -d, -f1 <<< "$line" | sed 's/[[:space:]]//g')
        [[ $mv == */* ]] || mv="$mv/$(cut -d, -f2 <<< "$line" | sed 's/[[:space:]]//g')"
        info "  dkms remove $mv -k $kver"
        sudo dkms remove "$mv" -k "$kver" || warn "dkms remove $mv -k $kver failed — continuing"
    done < <(dkms status -k "$kver" 2>/dev/null || true)
}

removed_names=(); removed_kvers=()
for i in "${!E_NAME[@]}"; do
    [[ ${E_PLAN[i]} == remove ]] || continue
    info "Removing ${E_NAME[i]} (${E_STATE[i]})"
    # DKMS state goes whenever no kept kernel shares the kver (also for
    # half-removed kernels whose modules dir is already gone).
    if [[ -n ${E_KVER[i]} ]] && ! _bk_kver_still_used "${E_KVER[i]}"; then
        _dkms_remove "${E_KVER[i]}"
    fi
    while IFS= read -r f; do
        [[ -n $f && ( -e $f || -L $f ) ]] || continue
        info "  rm $f"
        sudo rm -f -- "$f"
    done <<< "${E_FILES[i]}"
    if [[ -n ${E_MODDIR[i]} ]]; then
        _rm_moddir "${E_MODDIR[i]}"
    elif [[ ${E_KIND[i]} == kt && -n ${E_KVER[i]} && -d $BK_MODULES/${E_KVER[i]} ]]; then
        info "  kept $BK_MODULES/${E_KVER[i]} (still used by another kernel)"
    fi
    removed_names+=("${E_NAME[i]}"); removed_kvers+=("${E_KVER[i]}")
done

# Last kernel-test kernel gone → the GRUB script has nothing left to emit.
# /etc/sysctl.d/99-sysrq.conf is deliberately left in place (useful on any kernel).
if [[ -f $BK_GRUB_SCRIPT ]] && ! compgen -G "$BK_BOOT/vmlinuz-kt-*" > /dev/null \
    && ! grep -lqF "$BK_KT_HEADER" "$BK_PRESETS"/*.preset 2>/dev/null; then
    info "No kernel-test kernel left — removing $BK_GRUB_SCRIPT"
    sudo rm -f -- "$BK_GRUB_SCRIPT"
fi

if command -v grub-mkconfig > /dev/null 2>&1; then
    info "Updating GRUB (sudo grub-mkconfig)..."
    sudo grub-mkconfig -o "$BK_GRUB_CFG"
else
    warn "grub-mkconfig not found — regenerate the GRUB config by hand"
fi

# Never change the default silently: only warn.
if [[ -n $BK_SAVED_ENTRY ]]; then
    for j in "${!removed_names[@]}"; do
        if [[ $BK_SAVED_ENTRY == *"${removed_names[j]}"* || \
              ( -n ${removed_kvers[j]} && $BK_SAVED_ENTRY == *"${removed_kvers[j]}"* ) ]]; then
            warn "GRUB saved_entry points at removed kernel ${removed_names[j]}:"
            warn "  $BK_SAVED_ENTRY"
            warn "  pick a new default:  grep -E \"^\\s*(menuentry|submenu)\" /boot/grub/grub.cfg"
            warn "                       sudo grub-set-default '<entry>'"
            break
        fi
    done
fi

info "Removed ${#removed_names[@]} entr$( ((${#removed_names[@]} == 1)) && echo y || echo ies)."
