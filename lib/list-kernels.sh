#!/bin/bash
# list-kernels.sh — read-only overview of every kernel on this system (KT-005).
#
#   make list-kernels [KEEP=5]
#
# One row per kernel: distro presets, kernel-test installs (healthy, running,
# orphaned, half-removed), /boot images without a preset and /lib/modules dirs
# nothing else accounts for.  PLAN is what 'make uninstall' (no target) would do
# with the same KEEP.  Never writes, never calls sudo.
set -euo pipefail
LIB_DIR="$(dirname "$0")"
# shellcheck source=lib/boot-kernels.sh
. "$LIB_DIR/boot-kernels.sh"

KEEP="${KEEP:-5}"
[[ $KEEP =~ ^[0-9]+$ ]] || { printf 'list-kernels: KEEP must be a non-negative integer\n' >&2; exit 1; }

bk_discover
bk_plan_prune

w=6
for i in "${!E_NAME[@]}"; do (( ${#E_NAME[i]} > w )) && w=${#E_NAME[i]}; done
kw=4
for i in "${!E_NAME[@]}"; do (( ${#E_KVER[i]} > kw )) && kw=${#E_KVER[i]}; done

fmt="%-${w}s %-2s %-${kw}s  %-16s %-16s %7s  %s\n"
# shellcheck disable=SC2059  # format built above from column widths
printf "$fmt" KERNEL "" KVER OWNER STATE SIZE PLAN

order() {  # distro first, then kt newest first, then the rest
    local i
    for i in "${!E_NAME[@]}"; do
        local grp=3
        case ${E_KIND[i]} in distro|image) grp=1 ;; kt) grp=2 ;; esac
        printf '%s\t%s\t%s\n' "$grp" "$(bk_version_key "${E_KVER[i]}")" "$i"
    done | sort -t $'\t' -k1,1n -k2,2Vr | cut -f3
}

reclaim=0; total_kt=0; grub_hit=0
while IFS= read -r i; do
    mark=""
    [[ -n ${E_KVER[i]} && ${E_KVER[i]} == "$BK_RUNNING" ]] && mark+="*"
    if bk_is_grub_default "$i"; then mark+=">"; grub_hit=1; fi
    kib=$(bk_entry_kib "$i")
    [[ ${E_PLAN[i]} == remove ]] && reclaim=$((reclaim + kib))
    [[ ${E_KIND[i]} == kt ]] && total_kt=$((total_kt + 1))
    # shellcheck disable=SC2059
    printf "$fmt" "${E_NAME[i]}" "$mark" "${E_KVER[i]:-?}" "${E_OWNER[i]}" \
        "${E_STATE[i]}" "$(bk_human "$kib")" "${E_PLAN[i]}"
done < <(order)

printf '\n* running (%s)   > GRUB default   KEEP=%s   kernel-test installs: %s   reclaimable by make uninstall: %s\n' \
    "$BK_RUNNING" "$KEEP" "$total_kt" "$(bk_human "$reclaim")"
if [[ -n $BK_SAVED_ENTRY && $grub_hit -eq 0 ]]; then
    printf 'note: GRUB saved_entry points at no installed kernel: %s\n' "$BK_SAVED_ENTRY"
fi
if [[ $BK_HAVE_PACMAN -eq 0 ]]; then
    printf 'note: pacman not found — leftover module dirs are listed but never removed\n'
fi
