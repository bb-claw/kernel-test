#!/bin/bash
# Test the devices of the laptop on the running kernel (KT-021).
#   make laptop-check             check, compare with the last result, store it in DATA_REPO/laptop/
#   make laptop-check NO_STORE=1  only show
#
# No root, changes no setting, never suspends. The devices are in tests/hw/laptop.txt.
# The data repo is public: results hold check names and values, no names, serials or addresses.
# Exit: 0 = pass, 1 = a check failed, 2 = nothing could be tested.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
R=${KT_LAPTOP_ROOT:-}          # fake root for the CI test
LIST=${HW_LIST:-$REPO_ROOT/tests/hw/laptop.txt}
KNOWN="$REPO_ROOT/tests/hw/known.txt"
DATA_REPO=${DATA_REPO:-$HOME/git/kernel-test-data}
NO_STORE=${NO_STORE:-0}

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
RES="$tmp/result"; : > "$RES"

ok()   { printf 'ok: %s\n'   "$*" >> "$RES"; }
bad()  { printf 'FAIL: %s\n' "$*" >> "$RES"; }
skip() { printf 'skip: %s\n' "$*" >> "$RES"; }
val()  { { printf '%s' "$(< "$1")"; } 2>/dev/null || true; }
is_num() { [[ $1 =~ ^-?[0-9]+$ ]]; }

# bound DRIVER[,DRIVER] — number of devices that use one of these drivers
bound() {
    local d l n=0 name
    for name in ${1//,/ }; do
        for d in "$R"/sys/bus/*/drivers/"$name"; do
            for l in "$d"/*; do [[ -L $l && ${l##*/} != module ]] && n=$((n + 1)); done
        done
    done
    printf '%s\n' "$n"
}

# iface_of DRIVER — network interface that uses this driver
iface_of() {
    local n
    for n in "$R"/sys/class/net/*; do
        [[ -e $n/device/driver && $(basename "$(readlink "$n/device/driver")") == "$1" ]] && { basename "$n"; return; }
    done
    return 0
}

# temp CHECK HWMON_NAME — every sensor with this name is between 5 and 105 °C
temp() {
    local h t seen=''
    for h in "$R"/sys/class/hwmon/*; do
        [[ $(val "$h/name") == "$2" ]] || continue
        t=$(val "$h/temp1_input")
        if ! is_num "$t"; then bad "$1: $2 cannot be read"; return; fi
        if (( t < 5000 || t > 105000 )); then bad "$1: $2 shows $((t / 1000)) °C"; return; fi
        seen+=" $((t / 1000))"
    done
    if [[ -n $seen ]]; then ok "$1:$seen °C"; else bad "$1: no sensor $2"; fi
}

# ── One function per check; the driver was already checked ────────────────────

# Highest speed in the "KEY link modes" list of ethtool, on stdin
speeds() {
    awk -v key="$1 link modes:" '
        { p = index($0, ":") }
        p { on = 0; s = $0; sub(/^[ \t]+/, "", s) }
        p && index(s, key) == 1 { on = 1 }
        on { line = $0; while (match(line, /[0-9]+base/)) { v = substr(line, RSTART, RLENGTH - 4) + 0; print v; line = substr(line, RSTART + RLENGTH) } }' | sort -un
}
check_ethernet() {
    local i speed et best before
    i=$(iface_of r8169)
    [[ -n $i ]] || { bad "ethernet-speed: no network interface"; return; }
    [[ $(val "$R/sys/class/net/$i/carrier") == 1 ]] || { skip "ethernet-speed: no cable, or the other side is off"; return; }
    speed=$(val "$R/sys/class/net/$i/speed")
    [[ $speed =~ ^[1-9][0-9]*$ ]] || { bad "ethernet-speed: link is up, but has no speed"; return; }
    et=$(ethtool "$i" 2>/dev/null || true)
    best=$(comm -12 <(speeds Advertised <<< "$et" | sort) <(speeds 'Link partner advertised' <<< "$et" | sort) | sort -n | tail -1)
    if [[ -z $best ]]; then   # ethtool missing or the other side says nothing: compare with the last check
        before=$(sed -nE 's/^ok: ethernet-speed: ([0-9]+) Mbit.*/\1/p' "${PREV:-/dev/null}")
        best=${before:-$speed}
    fi
    if (( speed < best )); then bad "ethernet-speed: $speed Mbit/s, $best are possible; suspended $SUSPENDS times since boot"
    else ok "ethernet-speed: $speed Mbit/s"; fi
}
check_wifi() {
    local i gw
    i=$(iface_of mt7921e)
    [[ -n $i ]] || { bad "wifi-link: no network interface"; return; }
    temp wifi-temp mt7921_phy0
    [[ $(val "$R/sys/class/net/$i/operstate") == up ]] || { skip "wifi-link: not connected"; return; }
    gw=$(ip -4 route show default dev "$i" 2>/dev/null | awk '{ print $3; exit }')
    [[ -n $gw ]] || { skip "wifi-link: connected, but no gateway"; return; }
    # A gateway may ignore ping, but it must answer the question for its address
    if ping -n -c 3 -i 0.3 -W 2 -I "$i" "$gw" > /dev/null 2>&1; then ok "wifi-link: the gateway answers"
    elif [[ $(ip neigh show "$gw" dev "$i" 2>/dev/null) == *REACHABLE* ]]; then ok "wifi-link: the gateway is reachable, ignores ping"
    else bad "wifi-link: connected, but the gateway does not answer"; fi
}
check_bluetooth() {
    local d
    for d in "$R"/sys/class/bluetooth/hci*; do [[ -e $d ]] && { ok "bluetooth-device: found"; return; }; done
    bad "bluetooth-device: the driver runs, but there is no Bluetooth device"
}
check_nvme() {
    local d s n=0
    for d in "$R"/sys/class/nvme/nvme*; do
        s=$(val "$d/state")
        [[ $s == live ]] || { bad "nvme-state: a disk is '${s:-missing}', want live"; return; }
        n=$((n + 1))
    done
    ok "nvme-state: $n disks live"
    temp nvme-temp nvme
}
check_cpufreq() {
    local p drv n=0 fixed=0
    drv=$(val "$R/sys/devices/system/cpu/cpu0/cpufreq/scaling_driver")
    [[ $drv == amd-pstate* ]] || { bad "cpufreq-driver: '${drv:-none}', want amd-pstate"; return; }
    ok "cpufreq-driver: $drv"
    for p in "$R"/sys/devices/system/cpu/cpu[0-9]*/cpufreq; do
        n=$((n + 1))
        (( $(val "$p/scaling_min_freq") < $(val "$p/scaling_max_freq") )) 2>/dev/null || fixed=$((fixed + 1))
    done
    if [[ $fixed == 0 ]]; then ok "cpufreq-range: lowest is below highest on $n CPUs"
    else bad "cpufreq-range: lowest is not below highest on $fixed of $n CPUs"; fi
}
check_cputemp() { temp cputemp-value k10temp; }
check_iommu() {
    local d
    for d in "$R"/sys/class/iommu/*; do [[ -e $d ]] && { ok "iommu-active: yes"; return; }; done
    bad "iommu-active: no"
}
check_kvm() {
    # -e first: opening would create a missing file
    # shellcheck disable=SC2188  # only opens the device
    if [[ -e $R/dev/kvm ]] && ( : <> "$R/dev/kvm" ) 2>/dev/null; then ok "kvm-open: /dev/kvm opens"; else bad "kvm-open: /dev/kvm does not open"; fi
}
check_sound() {
    local n
    n=$(val "$R/proc/asound/cards" | grep -E '^ *[0-9]+ \[' | grep -vci nvidia || true)
    if [[ ${n:-0} -gt 0 ]]; then ok "sound-card: $n besides the graphics card"; else bad "sound-card: none besides the graphics card"; fi
}
check_camera() {
    local d
    for d in "$R"/dev/video*; do [[ -e $d ]] && { ok "camera-device: found"; return; }; done
    bad "camera-device: the driver runs, but there is no /dev/video*"
}
check_battery() {
    local d t cap volt ac='' bat=''
    for d in "$R"/sys/class/power_supply/*; do
        t=$(val "$d/type")
        [[ $t == Mains ]] && ac=$(val "$d/online")
        [[ $t == Battery && $(val "$d/scope") != Device ]] || continue   # not the battery of a mouse
        cap=$(val "$d/capacity"); volt=$(val "$d/voltage_now"); bat=1
        if is_num "$cap" && is_num "$volt" && (( cap >= 0 && cap <= 100 && volt > 0 )); then ok "battery-values: readable"
        else bad "battery-values: capacity '$cap', voltage '$volt'"; fi
    done
    [[ -n $bat ]] || bad "battery-values: no battery"
    if [[ $ac == [01] ]]; then ok "battery-supply: readable"; else bad "battery-supply: no power supply"; fi
}
check_fans() {
    local h f n=0
    for h in "$R"/sys/class/hwmon/*; do
        [[ $(val "$h/name") == yogafan ]] || continue
        for f in "$h"/fan*_input; do
            is_num "$(val "$f")" || { bad "fans-speed: cannot be read"; return; }
            n=$((n + 1))
        done
    done
    if [[ $n -gt 0 ]]; then ok "fans-speed: $n fans readable"; else bad "fans-speed: no fan"; fi
}
check_clock() {
    local a b f="$R/sys/class/rtc/rtc0/since_epoch"
    a=$(val "$f"); sleep "${CLOCK_WAIT:-2}"; b=$(val "$f")
    if is_num "$a" && is_num "$b" && (( b - a >= 1 && b - a <= 4 )); then ok "clock-runs: yes"
    else bad "clock-runs: '$a', 2 s later '$b'"; fi
}

# Same reports as in 560_focus-kernel-log.sh
REPORTS='(^|[] ])(BUG: |WARNING: ([^ ]+:[0-9]+ at|CPU: |possible |suspicious |inconsistent |bad unlock|held lock|lock held|Nested lock))|Oops(:| \[#)|refcount_t:'
check_log() {
    local n
    journalctl -k -b --no-pager -o cat > "$tmp/log" 2>/dev/null || true
    [[ -s $tmp/log ]] || { skip "kernel-log: cannot be read, add yourself to the group systemd-journal"; return; }
    n=$(grep -cE "$REPORTS" "$tmp/log" || true)
    if [[ $n == 0 ]]; then ok "kernel-log: no kernel report since boot"
    else bad "kernel-log: $n reports since boot, first: $(grep -m1 -E "$REPORTS" "$tmp/log" | cut -c1-150)"; fi
}

# clean — remove what must not reach a public repo
clean() {
    local host; host=$(uname -n)
    sed -E -e "s/${host//[^A-Za-z0-9_-]/.}/<host>/g" \
        -e 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/<mac>/g' \
        -e 's/\b[0-9]{1,3}(\.[0-9]{1,3}){3}\b/<ip>/g' \
        -e 's/\b[0-9a-fA-F]{1,4}(:[0-9a-fA-F]{0,4}){2,7}/<ip>/g'
}

# ── Run ───────────────────────────────────────────────────────────────────────

KVER=$(uname -r)
SUSPENDS=$(val "$R/sys/power/suspend_stats/success"); SUSPENDS=${SUSPENDS:-0}
TAINT=$(val "$R/proc/sys/kernel/tainted"); TAINT=${TAINT:-0}
STORE="$DATA_REPO/laptop"
PREV=''
[[ ! -d $STORE ]] || PREV=$(find "$STORE" -maxdepth 1 -name '*.txt' | sort | tail -1)

list() { grep -vE '^(#|[[:space:]]*$)' "$LIST" | sed -E 's/[[:space:]]*;[[:space:]]*/\t/g'; }
[[ -f $LIST ]] || { warn "no hardware list: $LIST"; exit 2; }
shopt -s nullglob
drivers=0; found=0
while IFS=$'\t' read -r check device driver _; do
    [[ $check == - ]] && continue
    if [[ $driver != - ]]; then
        drivers=$((drivers + 1)); n=$(bound "$driver")
        if [[ $n == 0 ]]; then bad "$check-driver: $device: no device uses ${driver//,/ or }"; continue; fi
        found=$((found + 1))
        before=$(sed -nE "s/^ok: $check-driver: ([0-9]+) .*/\1/p" "${PREV:-/dev/null}")
        if [[ -n $before && $n -lt $before ]]; then bad "$check-driver: $n devices use ${driver//,/ or }, before $before"
        else ok "$check-driver: $n use ${driver//,/ or }"; fi
    fi
    if declare -F "check_$check" > /dev/null; then "check_$check"; fi
done < <(list)
[[ $drivers == 0 || $found -gt 0 ]] || { warn "NOT TESTED: none of the devices in $LIST is here. Is this the right computer?"; exit 2; }
check_log

{
    printf 'Kernel: %s\nDate: %s\n' "$KVER" "$(date +%F_%H-%M-%S)"
    printf 'Suspended since boot: %s\n' "$SUSPENDS"
    if (( TAINT & 4097 )); then echo "Tainted: $TAINT, module from outside the kernel (NVIDIA): kernel developers do not accept reports from this kernel"
    else echo "Tainted: $TAINT"; fi
    echo; cat "$RES"
} | clean > "$tmp/out"

# ── Feedback ──────────────────────────────────────────────────────────────────

names() { sed -nE "s/^$1: ([a-z0-9-]+): .*/\1/p" "$2" | sort -u; }
names FAIL "$tmp/out" > "$tmp/now"; : > "$tmp/before"
[[ -z $PREV ]] || names FAIL "$PREV" > "$tmp/before"
names ok "$tmp/out" > "$tmp/good"
show() {   # show TITLE FILE_WITH_NAMES
    [[ -s $2 ]] || return 0
    printf '\n%s:\n' "$1"
    while read -r name; do
        sed -nE "s/^(FAIL|ok): ($name: .*)/  \2/p" "$tmp/out"
        [[ $3 == 1 ]] || continue
        awk -F' *\\| *' -v c="$name" '$1 == c { printf "      known: %s\n      %s\n", $2, $3 }' "$KNOWN"
    done < "$2"
}
sed -n '1,/^$/p' "$tmp/out"
if [[ -n $PREV ]]; then printf 'Compared with: %s\n' "$(sed -n 's/^Kernel: //p' "$PREV"), $(sed -n 's/^Date: //p' "$PREV")"
else echo "Compared with: nothing, this is the first check"; fi
comm -13 "$tmp/before" "$tmp/now" > "$tmp/new"; comm -12 "$tmp/before" "$tmp/now" > "$tmp/still"
comm -12 "$tmp/before" "$tmp/good" > "$tmp/fixed"
printf 'Result: %s failed, %s of them new, %s checks passed\n' "$(wc -l < "$tmp/now")" "$(wc -l < "$tmp/new")" "$(wc -l < "$tmp/good")"
show "NEW failures" "$tmp/new" 1
show "Still failing" "$tmp/still" 1
show "Fixed since the last check" "$tmp/fixed" 0
printf '\nPassed:\n'; sed -n 's/^ok: /  /p' "$tmp/out"
if grep -q '^skip:' "$tmp/out"; then printf '\nNot tested:\n'; sed -n 's/^skip: /  /p' "$tmp/out"; fi

# ── Store ─────────────────────────────────────────────────────────────────────

if [[ $NO_STORE == 1 ]]; then printf '\nNot stored (NO_STORE=1)\n'
elif [[ ! -d $DATA_REPO/.git ]]; then warn "not stored: $DATA_REPO is not a git repository"
else
    name="$(date +%F_%H-%M-%S)-${KVER//[^A-Za-z0-9._+-]/_}.txt"
    mkdir -p "$STORE"; cp "$tmp/out" "$STORE/$name"
    git -C "$DATA_REPO" add -- "laptop/$name"
    git -C "$DATA_REPO" commit -q -m "chore(laptop): add check of $KVER" -- "laptop/$name" \
        || { warn "could not commit $STORE/$name"; exit 2; }
    printf '\nStored: %s (committed, not pushed)\n' "$STORE/$name"
fi
[[ ! -s $tmp/now ]]
