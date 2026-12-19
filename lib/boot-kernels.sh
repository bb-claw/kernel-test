#!/bin/bash
# boot-kernels.sh — discover, classify and plan removal of installed kernels.
# Sourced by lib/uninstall.sh and lib/list-kernels.sh so the uninstall plan and
# the list can never disagree.  Pure: reads the filesystem, never writes.
#
# Env:
#   KT_UNINSTALL_ROOT  fake root prefix for tests (default: empty = real /)
#   KEEP               healthy kernel-test kernels to keep, running one counted (default 5)
#   BOOT_SUFFIX / KVER single-target selection (lib/uninstall.sh only)
#   BK_PACMAN          pacman binary (default pacman; tests point it elsewhere)
#
# After bk_discover + bk_plan, entry i is described by:
#   E_NAME   preset basename / vmlinuz suffix / "(modules only)"
#   E_KIND   kt | suspect | distro | image | modules
#   E_KVER   kernel release (uname -r form) or ""
#   E_STATE  running | healthy | half-removed | orphan | no-preset | distro |
#            image-only | modules-only | leftover-modules | suspect
#   E_OWNER  pacman package(s) | kernel-test | none
#   E_PLAN   keep | remove | -        (- = never touched by uninstall)
#   E_FILES  newline-separated /boot + /etc files that belong to the entry
#   E_MODDIR /lib/modules/<kver> path to remove with the entry, or ""
#   E_WHY    reason shown in the plan
#
# shellcheck disable=SC2034  # E_*/BK_* globals are consumed by the sourcing script

BK_ROOT="${KT_UNINSTALL_ROOT:-}"
BK_BOOT="$BK_ROOT/boot"
BK_PRESETS="$BK_ROOT/etc/mkinitcpio.d"
BK_MODULES="$BK_ROOT/lib/modules"
BK_GRUB_SCRIPT="$BK_ROOT/etc/grub.d/06_kernel-test"
BK_GRUB_CFG="$BK_ROOT/boot/grub/grub.cfg"
BK_PACMAN="${BK_PACMAN:-pacman}"
BK_KT_HEADER='# mkinitcpio preset for kernel-test'

E_NAME=(); E_KIND=(); E_KVER=(); E_STATE=(); E_OWNER=(); E_PLAN=()
E_FILES=(); E_MODDIR=(); E_WHY=(); E_IMAGE=(); E_MTIME=()
BK_RUNNING=""
BK_HAVE_PACMAN=0
BK_SAVED_ENTRY=""

# ── Helpers ───────────────────────────────────────────────────────────────────

# Value of KEY=... in a preset, quotes stripped.  Presets are never sourced:
# they would run as root and are not ours to trust.
_bk_preset_get() {
    local preset="$1" key="$2"
    grep -m1 -E "^[[:space:]]*${key}=" "$preset" 2>/dev/null \
        | sed -E 's/^[^=]*=//; s/[[:space:]]+#.*$//; s/^["'\'']//; s/["'\'']$//' || true
}

# Kernel release embedded in a bzImage ("... version 7.3.9-rc1-localconfig+ (...)").
_bk_image_kver() {
    [[ -f $1 ]] || return 0
    file -bL "$1" 2>/dev/null | grep -oE 'version [^ ,]+' | head -1 | cut -d' ' -f2 || true
}

# pacman package owning a path (a -headers package only if nothing else owns it);
# empty if unowned or pacman is unavailable.
_bk_owner() {
    [[ $BK_HAVE_PACMAN -eq 1 ]] || return 0
    local pkgs
    pkgs=$("$BK_PACMAN" -Qqo "$1" 2>/dev/null | sort -u || true)
    [[ -n $pkgs ]] || return 0
    grep -v -- '-headers$' <<< "$pkgs" | head -1 | grep . || head -1 <<< "$pkgs"
}

# Absolute path from a preset value (/boot/...) inside the (fake) root.
_bk_rooted() { [[ -n $1 ]] && printf '%s%s' "$BK_ROOT" "$1"; }

# Sort key: -rcN → ~rcN so sort -V ranks 7.3.7-rc1 < 7.3.7-rc2 < 7.3.7 < 7.3.10-rc1.
bk_version_key() {
    local v="$1"
    [[ -n $v ]] || v="0"
    printf '%s' "$v" | sed -E 's/-rc([0-9]+)/~rc\1/'
}

# Version from a kt suffix, used when the kver is unknown.
_bk_suffix_version() {
    grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?(-rc[0-9]+)?' <<< "$1" | head -1 || true
}

_bk_add() {  # name kind kver state owner image files moddir
    E_NAME+=("$1"); E_KIND+=("$2"); E_KVER+=("$3"); E_STATE+=("$4")
    E_OWNER+=("$5"); E_IMAGE+=("$6"); E_FILES+=("$7"); E_MODDIR+=("$8")
    E_PLAN+=("-"); E_WHY+=("")
    local m=0
    [[ -n $6 && -f $6 ]] && m=$(stat -c %Y "$6" 2>/dev/null || echo 0)
    E_MTIME+=("$m")
}

# Files a kt install owns for <suffix>, plus whatever paths its preset names.
_bk_kt_files() {
    local suffix="$1" preset="${2:-}" p v
    {
        printf '%s\n' "$BK_BOOT/vmlinuz-$suffix" "$BK_BOOT/initramfs-$suffix.img" \
            "$BK_BOOT/initramfs-$suffix-fallback.img" "$BK_BOOT/System.map-$suffix"
        if [[ -n $preset ]]; then
            printf '%s\n' "$preset" "$BK_PRESETS/$suffix.conf"
            for p in ALL_kver default_image fallback_image; do
                v=$(_bk_preset_get "$preset" "$p")
                # only paths inside /boot — a preset never makes us delete elsewhere
                [[ $v == /boot/* && $v != *..* ]] && _bk_rooted "$v" && printf '\n'
            done
        fi
    } | awk 'NF && !seen[$0]++'
}

# Classify a preset: kt (header or own .conf), suspect (kt-like name only), distro.
_bk_preset_kind() {
    local preset="$1" base cfg
    base=$(basename "$preset" .preset)
    if head -1 "$preset" 2>/dev/null | grep -qF "$BK_KT_HEADER"; then
        echo kt; return
    fi
    cfg=$(_bk_preset_get "$preset" ALL_config)
    if [[ $cfg == "/etc/mkinitcpio.d/$base.conf" ]]; then
        echo kt; return
    fi
    case $base in
        linux*) echo distro ;;
        kt-*|*config*-x86_64|*config|stable-rc-*|mainline-*|stable-*) echo suspect ;;
        *) echo distro ;;
    esac
}

# ── Discovery ─────────────────────────────────────────────────────────────────

bk_discover() {
    local preset base kind image kver state owner f suffix d moddir
    declare -A seen_image=() seen_kver=()

    BK_RUNNING=$(uname -r)
    command -v "$BK_PACMAN" > /dev/null 2>&1 && BK_HAVE_PACMAN=1 || BK_HAVE_PACMAN=0
    BK_SAVED_ENTRY=$(grub-editenv list 2>/dev/null | grep '^saved_entry=' | cut -d= -f2- || true)

    # 1. Presets (exactly *.preset — .pacsave/.pacnew never match).
    for preset in "$BK_PRESETS"/*.preset; do
        [[ -f $preset ]] || continue
        base=$(basename "$preset" .preset)
        kind=$(_bk_preset_kind "$preset")
        image=$(_bk_rooted "$(_bk_preset_get "$preset" ALL_kver)")
        [[ -n $image ]] && seen_image[$image]=1
        kver=$(grep -m1 '^# Kernel version:' "$preset" | sed 's/^# Kernel version:[[:space:]]*//' || true)
        [[ -n $kver ]] || kver=$(_bk_image_kver "$image")

        if [[ $kind == kt ]]; then
            moddir=""
            [[ -n $kver ]] && moddir="$BK_MODULES/$kver"
            if [[ -z $image || ! -f $image ]]; then
                state=orphan
            elif [[ -n $kver && $kver == "$BK_RUNNING" ]]; then
                state=running
            elif [[ -n $kver && ! -d $moddir ]]; then
                state=half-removed
            else
                state=healthy
            fi
            _bk_add "$base" kt "$kver" "$state" kernel-test "$image" \
                "$(_bk_kt_files "$base" "$preset")" "$moddir"
        elif [[ $kind == suspect ]]; then
            _bk_add "$base" suspect "$kver" suspect none "$image" "" ""
        else
            # Manjaro/Arch images are written by a hook, not owned by the
            # package; the modules dir is.
            owner=$(_bk_owner "$image")
            [[ -n $owner || -z $kver ]] || owner=$(_bk_owner "$BK_MODULES/$kver")
            [[ -n $owner ]] || owner=$(_bk_owner "$preset")
            _bk_add "$base" distro "$kver" distro "${owner:-none}" "$image" "" ""
        fi
        [[ -n $kver ]] && seen_kver[$kver]=1
    done

    # 2. Images no preset references.
    for f in "$BK_BOOT"/vmlinuz-*; do
        [[ -f $f && -z ${seen_image[$f]:-} ]] || continue
        suffix=${f#"$BK_BOOT"/vmlinuz-}
        kver=$(_bk_image_kver "$f")
        if [[ $suffix == kt-* ]]; then
            moddir=""
            [[ -n $kver ]] && moddir="$BK_MODULES/$kver"
            state=no-preset
            [[ -n $kver && $kver == "$BK_RUNNING" ]] && state=running
            _bk_add "$suffix" kt "$kver" "$state" kernel-test "$f" \
                "$(_bk_kt_files "$suffix")" "$moddir"
        else
            owner=$(_bk_owner "$f")
            [[ -n $owner || -z $kver ]] || owner=$(_bk_owner "$BK_MODULES/$kver")
            _bk_add "$suffix" image "$kver" image-only "${owner:-none}" "$f" "" ""
        fi
        [[ -n $kver ]] && seen_kver[$kver]=1
    done

    # 3. Module dirs nothing above accounts for.
    for d in "$BK_MODULES"/*/; do
        [[ -d $d ]] || continue
        kver=$(basename "$d")
        [[ -z ${seen_kver[$kver]:-} ]] || continue
        owner=$(_bk_owner "$BK_MODULES/$kver")
        if [[ $kver == "$BK_RUNNING" ]]; then
            state=running
        elif [[ -n $owner ]]; then
            state=modules-only
        else
            state=leftover-modules
        fi
        _bk_add "(modules only)" modules "$kver" "$state" "${owner:-none}" "" "" \
            "$BK_MODULES/$kver"
    done
}

# ── Planning ──────────────────────────────────────────────────────────────────

# Is <kver>'s modules dir still needed by an entry that is not being removed?
_bk_kver_still_used() {
    local kver="$1" j
    for j in "${!E_NAME[@]}"; do
        [[ ${E_KVER[j]} == "$kver" && ${E_PLAN[j]} != remove ]] || continue
        [[ ${E_KIND[j]} == modules ]] && continue
        return 0
    done
    [[ $kver == "$BK_RUNNING" ]]
}

# Healthy (bootable) kt entries, newest first: index per line.
bk_healthy_newest_first() {
    local i key
    for i in "${!E_NAME[@]}"; do
        [[ ${E_KIND[i]} == kt ]] || continue
        [[ ${E_STATE[i]} == healthy || ${E_STATE[i]} == running ]] || continue
        if [[ -n ${E_KVER[i]} ]]; then key=$(bk_version_key "${E_KVER[i]}")
        else key=$(bk_version_key "$(_bk_suffix_version "${E_NAME[i]}")"); fi
        printf '%s\t%s\t%s\n' "$key" "${E_MTIME[i]}" "$i"
    done | sort -t $'\t' -k1,1V -k2,2n | tac | cut -f3
}

# Plan prune mode (no target): keep running + newest up to KEEP, remove the rest
# of the healthy kt kernels, all kt debris and unowned leftover module dirs.
bk_plan_prune() {
    local keep="${KEEP:-5}" kept=0 i
    for i in "${!E_NAME[@]}"; do
        if [[ ${E_KIND[i]} == kt && ${E_STATE[i]} == running ]]; then
            E_PLAN[i]=keep; E_WHY[i]="running kernel"; kept=$((kept + 1))
        fi
    done
    while IFS= read -r i; do
        [[ -n $i && ${E_PLAN[i]} != keep ]] || continue
        if (( kept < keep )); then
            E_PLAN[i]=keep; E_WHY[i]="newest (KEEP=$keep)"; kept=$((kept + 1))
        else
            E_PLAN[i]=remove; E_WHY[i]="beyond KEEP=$keep"
        fi
    done < <(bk_healthy_newest_first)
    for i in "${!E_NAME[@]}"; do
        case ${E_KIND[i]}:${E_STATE[i]} in
            kt:orphan)       E_PLAN[i]=remove; E_WHY[i]="image missing" ;;
            kt:half-removed) E_PLAN[i]=remove; E_WHY[i]="modules dir missing" ;;
            kt:no-preset)    E_PLAN[i]=remove; E_WHY[i]="no preset" ;;
            modules:leftover-modules)
                if [[ $BK_HAVE_PACMAN -eq 1 ]]; then
                    E_PLAN[i]=remove; E_WHY[i]="no image, no preset, no pacman owner"
                else
                    E_WHY[i]="pacman unavailable — ownership unproven, not removed"
                fi ;;
            suspect:*) E_WHY[i]="kernel-test-like name without kernel-test header — not touched" ;;
        esac
    done
    bk_resolve_moddirs
}

# Plan single-target mode.  Returns non-zero (with BK_REFUSE set) when refused.
BK_REFUSE=""
bk_plan_target() {
    local suffix="${BOOT_SUFFIX:-}" kver="${KVER:-}" keep="${KEEP:-5}"
    local i hits=0 healthy=0 healthy_hit=0
    for i in "${!E_NAME[@]}"; do
        if [[ ( -n $suffix && ${E_NAME[i]} == "$suffix" ) || \
              ( -z $suffix && -n $kver && ${E_KVER[i]} == "$kver" ) ]]; then
            [[ ${E_KIND[i]} == modules ]] && continue
            hits=$((hits + 1))
            if [[ ${E_KIND[i]} != kt ]]; then
                BK_REFUSE="${E_NAME[i]} is not a kernel-test install (${E_STATE[i]}) — not touched"; return 1
            fi
            if [[ ${E_STATE[i]} == running ]]; then
                BK_REFUSE="${E_NAME[i]} is the running kernel ($BK_RUNNING) — refusing"; return 1
            fi
            E_PLAN[i]=remove; E_WHY[i]="requested"
            [[ ${E_STATE[i]} == healthy ]] && healthy_hit=$((healthy_hit + 1))
        fi
    done
    (( hits > 0 )) || { BK_REFUSE="no installed kernel matches ${suffix:-KVER=$kver}"; return 1; }
    for i in "${!E_NAME[@]}"; do
        [[ ${E_KIND[i]} == kt ]] || continue
        [[ ${E_STATE[i]} == healthy || ${E_STATE[i]} == running ]] && healthy=$((healthy + 1))
    done
    if (( healthy_hit > 0 && healthy - healthy_hit < keep )); then
        BK_REFUSE="removing would leave $((healthy - healthy_hit)) bootable kernel-test kernel(s), below KEEP=$keep — pass KEEP=$((healthy - healthy_hit)) to override"
        for i in "${!E_NAME[@]}"; do [[ ${E_PLAN[i]} == remove ]] && E_PLAN[i]=-; done
        return 1
    fi
    for i in "${!E_NAME[@]}"; do
        [[ ${E_KIND[i]} == kt && ${E_PLAN[i]} != remove ]] && E_PLAN[i]=keep
    done
    bk_resolve_moddirs
}

# Drop a removed entry's modules dir when another kept entry (or the running
# kernel) still uses the same kver, or when pacman owns it.
bk_resolve_moddirs() {
    local i
    for i in "${!E_NAME[@]}"; do
        [[ ${E_PLAN[i]} == remove && -n ${E_MODDIR[i]} ]] || continue
        if [[ ! -d ${E_MODDIR[i]} ]] || _bk_kver_still_used "${E_KVER[i]}" \
            || [[ -n $(_bk_owner "${E_MODDIR[i]}") ]]; then
            E_MODDIR[i]=""
        fi
    done
}

# Size in KiB of everything an entry occupies (image, initramfs, modules).
bk_entry_kib() {
    local i="$1" paths=() f
    while IFS= read -r f; do [[ -n $f && -e $f ]] && paths+=("$f"); done <<< "${E_FILES[i]}"
    [[ -n ${E_IMAGE[i]} && -e ${E_IMAGE[i]} ]] && paths+=("${E_IMAGE[i]}")
    if [[ ${E_KIND[i]} == distro || ${E_KIND[i]} == image ]]; then
        local s="${E_IMAGE[i]#"$BK_BOOT"/vmlinuz-}"
        for f in "$BK_BOOT/initramfs-$s.img" "$BK_BOOT/initramfs-$s-fallback.img"; do
            [[ -e $f ]] && paths+=("$f")
        done
    fi
    [[ -n ${E_KVER[i]} && -d $BK_MODULES/${E_KVER[i]} ]] && paths+=("$BK_MODULES/${E_KVER[i]}")
    [[ ${#paths[@]} -gt 0 ]] || { echo 0; return; }
    du -sck -- "${paths[@]}" 2>/dev/null | tail -1 | cut -f1 || echo 0
}

bk_human() {  # KiB → human
    local k="$1"
    if (( k >= 1048576 )); then printf '%d.%dG' $((k / 1048576)) $((k % 1048576 * 10 / 1048576))
    elif (( k >= 1024 )); then printf '%dM' $((k / 1024))
    else printf '%dK' "$k"; fi
}

# Does GRUB's saved_entry point at entry i?
bk_is_grub_default() {
    local i="$1"
    [[ -n $BK_SAVED_ENTRY ]] || return 1
    [[ ${E_KIND[i]} == modules ]] && return 1
    # 06_kernel-test titles: "kernel-test: <suffix>"; 10_linux ids embed the
    # vmlinuz suffix ("gnulinux-7.3-x86_64-advanced-<uuid>") or the kver.
    local img="${E_IMAGE[i]##*/vmlinuz-}"
    [[ ${E_KIND[i]} == kt && $BK_SAVED_ENTRY == *"${E_NAME[i]}"* ]] && return 0
    [[ -n ${E_IMAGE[i]} && $BK_SAVED_ENTRY == *"gnulinux-$img-"* ]] && return 0
    [[ -n ${E_KVER[i]} && $BK_SAVED_ENTRY == *"gnulinux-${E_KVER[i]}-"* ]]
}

# The plan as text lines: "<PLAN>\t<name>\t<kver>\t<state>\t<why>" (stable order).
bk_plan_lines() {
    local i
    for i in "${!E_NAME[@]}"; do
        printf '%s\t%s\t%s\t%s\t%s\n' "${E_PLAN[i]}" "${E_NAME[i]}" \
            "${E_KVER[i]:-?}" "${E_STATE[i]}" "${E_WHY[i]}"
    done
}
