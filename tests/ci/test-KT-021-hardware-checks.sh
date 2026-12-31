#!/bin/bash
# KT-021 — checks for the hardware we own: laptop-check and "Your hardware" in lkml-scan.
#
# CAPs: cap.hw.laptop-check, cap.dev-cycle.lkml-scan
#
# No real device and no network: a made-up /sys, made-up mails, fake ethtool, ip, ping, journalctl.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
tmpdir; T="$_LAST_TMPDIR"
F="$T/template"; D="$T/data"

put() { mkdir -p "$(dirname "$F/$1")"; printf '%s\n' "$2" > "$F/$1"; }
bind() {   # bind BUS DRIVER DEVICE...
    local d="$F/sys/bus/$1/drivers/$2" x; shift 2
    mkdir -p "$d"; ln -sfn /nowhere "$d/module"
    for x in "$@"; do mkdir -p "$F/sys/devices/$x"; ln -sfn "$F/sys/devices/$x" "$d/$x"; ln -sfn "$d" "$F/sys/devices/$x/driver"; done
}
template() {   # a healthy laptop
    bind pci r8169 eth; bind pci mt7921e wl; bind pci nvme n0 n1; bind pci k10temp k; bind pci xhci_hcd x
    bind pci ahci a; bind pci snd_hda_intel s; bind usb btusb b; bind usb uvcvideo u; bind hid hid-multitouch t
    bind platform yogafan y; bind platform ideapad_acpi i; bind platform rtc_cmos r; bind platform sp5100-tco w
    mkdir -p "$F"/sys/class/net/{lan0,wl0} "$F"/sys/class/{bluetooth/hci0,iommu/ivhd0} "$F/dev"
    ln -s "$F/sys/devices/eth" "$F/sys/class/net/lan0/device"; ln -s "$F/sys/devices/wl" "$F/sys/class/net/wl0/device"
    put sys/class/net/lan0/carrier 1; put sys/class/net/lan0/speed 1000; put sys/class/net/wl0/operstate up
    put sys/class/nvme/nvme0/state live; put sys/class/nvme/nvme1/state live
    local n=0 s
    for s in mt7921_phy0 nvme k10temp; do put "sys/class/hwmon/hwmon$n/name" $s; put "sys/class/hwmon/hwmon$n/temp1_input" 45000; n=$((n + 1)); done
    put sys/class/hwmon/hwmon9/name yogafan; put sys/class/hwmon/hwmon9/fan1_input 0
    put sys/devices/system/cpu/cpu0/cpufreq/scaling_driver amd-pstate-epp
    put sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq 400000; put sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq 4400000
    put sys/class/power_supply/AC/type Mains; put sys/class/power_supply/AC/online 1
    put sys/class/power_supply/B/type Battery; put sys/class/power_supply/B/capacity 80; put sys/class/power_supply/B/voltage_now 17000000
    put sys/class/power_supply/mouse/type Battery; put sys/class/power_supply/mouse/scope Device
    put sys/power/suspend_stats/success 0; put proc/sys/kernel/tainted 0
    put proc/asound/cards ' 1 [Generic        ]: HDA-Intel - x'
    : > "$F/dev/kvm"; : > "$F/dev/video0"
    mkdir -p "$F/sys/class/rtc/rtc0"; mkfifo "$F/sys/class/rtc/rtc0/since_epoch"
}
template
laptop() { F="$T/root-${1:-main}"; rm -rf "$F"; cp -a "$T/template" "$F"; }   # laptop [NAME]: a new healthy one
state() { find "$F" ! -type p -printf '%p %l %s %T@\n' | sort | sha256sum; }
HOST=$(uname -n)
mkdir -p "$T/bin"
cat > "$T/bin/ethtool" <<'S'
#!/bin/sh
printf '\tAdvertised link modes:  100baseT/Full\n\t                        1000baseT/Full\n\tAdvertised pause frame use: No\n'
[ -z "$PARTNER" ] || printf '\tLink partner advertised link modes:  10baseT/Full\n\t                                     %sbaseT/Full\n\tSpeed: x\n' "$PARTNER"
S
printf '#!/bin/sh\ncase "$*" in *route*) echo "default via 192.0.2.1 dev wl0";; esac\n' > "$T/bin/ip"
printf '#!/bin/sh\nexit "${PING:-0}"\n' > "$T/bin/ping"
printf '#!/bin/sh\ncat "$KLOG"\n' > "$T/bin/journalctl"
for c in sudo rtcwake systemctl; do printf '#!/bin/sh\necho "%s $*" >> "%s"\n' $c "$T/forbidden" > "$T/bin/$c"; done
chmod +x "$T"/bin/*
echo 'Linux version 7.4' > "$T/klog"

run() { rc=0; OUT=$("$@" 2>&1) || rc=$?; }
check() {   # check [VAR=value...]
    local feeder
    ( trap '' PIPE; t=1000; for _ in 1 2; do echo $t > "$F/sys/class/rtc/rtc0/since_epoch"; t=$((t + ${TICK:-2})); sleep 0.1; done ) 2>/dev/null & feeder=$!
    run env KT_LAPTOP_ROOT="$F" DATA_REPO="$D" KLOG="$T/klog" PARTNER=1000 CLOCK_WAIT=0.2 PATH="$T/bin:$PATH" "$@" "$REPO/scripts/laptop-check.sh"
    kill $feeder 2>/dev/null || true; wait $feeder 2>/dev/null || true
}
section() { awk -v s="$1" 'index($0, s) == 1 { on = 1; next } /^[A-Z]/ { on = 0 } on' <<< "$OUT"; }

begin_test "a healthy laptop"
laptop
before=$(state)
check NO_STORE=1
assert_eq "$rc" 0 "exit code"
assert_contains "$OUT" "Result: 0 failed, 0 of them new, 32 checks passed" "all checks pass"
assert_not_contains "$OUT" "Not tested" "nothing skipped"
assert_eq "$(state)" "$before" "changes nothing"
if [[ -e $T/forbidden ]]; then fail "called: $(cat "$T/forbidden")"; else pass "no sudo, no suspend"; fi

begin_test "every check on the list exists and can fail"
# Each case has its own laptop, so four run at the same time; the results are compared afterwards.
cases=()
start() {   # start NAME EXPECTED_TEXT [VAR=value...] — in the background
    local name="$1"; cases+=("$name|$2"); shift 2
    while [[ $(jobs -rp | wc -l) -ge 4 ]]; do wait -n || true; done
    ( check NO_STORE=1 "$@"; printf '%s' "$OUT" > "$T/$name.out"; printf '%s' "$rc" > "$T/$name.rc" ) &
}
while IFS=$'\t' read -r check device driver _; do
    [[ $driver != - ]] || continue
    laptop "$check"; rm -rf "$F"/sys/bus/*/drivers/"${driver%%,*}"
    start "$check" "$check-driver: $device"
done < <(grep -vE '^(#|$)' "$REPO/tests/hw/laptop.txt" | sed -E 's/ *; */\t/g')
broken() {   # broken NAME FILE VALUE [ENV]
    laptop "$1"; [[ $2 == - ]] || put "$2" "$3"
    start "$1" "$1:" "${@:4}"
}
broken ethernet-speed sys/class/net/lan0/speed 100
broken wifi-link - - PING=1
broken nvme-state sys/class/nvme/nvme1/state dead
broken cpufreq-range sys/devices/system/cpu/cpu0/cpufreq/scaling_min_freq 4400000
broken cpufreq-driver sys/devices/system/cpu/cpu0/cpufreq/scaling_driver acpi-cpufreq
broken cputemp-value sys/class/hwmon/hwmon2/temp1_input 0
broken battery-values sys/class/power_supply/B/voltage_now 0
broken sound-card proc/asound/cards ' 0 [NVidia ]: HDA-Intel - HDA NVidia'
TICK=0 broken clock-runs - -
laptop kvm-open; rm "$F/dev/kvm"; start kvm-open "kvm-open:"
wait
for c in "${cases[@]}"; do
    name=${c%%|*}; OUT=$(< "$T/$name.out")
    assert_eq "$(< "$T/$name.rc")" 1 "$name: exit code"
    assert_contains "$(section 'NEW failures')" "${c#*|}" "$name: failure shown"
done
if [[ -e $T/root-kvm-open/dev/kvm ]]; then fail "the check created /dev/kvm"; else pass "the check creates no file"; fi

begin_test "not connected is not a failure"
laptop; put sys/class/net/lan0/carrier 0; put sys/class/net/wl0/operstate down
check NO_STORE=1
assert_eq "$rc" 0 "exit code"
assert_contains "$(section 'Not tested')" "ethernet-speed: no cable" "no cable: shown"
assert_contains "$(section 'Not tested')" "wifi-link: not connected" "no Wi-Fi: shown"
laptop; put sys/class/net/lan0/speed 100
check NO_STORE=1 PARTNER=100
assert_eq "$rc" 0 "the other side only offers 100 Mbit/s: fine"

begin_test "another computer"
F="$T/empty"; mkdir -p "$F/sys"
run env KT_LAPTOP_ROOT="$F" DATA_REPO="$D" KLOG="$T/klog" PATH="$T/bin:$PATH" NO_STORE=1 "$REPO/scripts/laptop-check.sh"
assert_eq "$rc" 2 "exit 2"; assert_contains "$OUT" "NOT TESTED" "says so"

begin_test "results are stored and compared"
git init -q "$D"; git -C "$D" config user.name t; git -C "$D" config user.email t@example.org
laptop; check
assert_eq "$rc" 0 "first check"
assert_contains "$OUT" "this is the first check" "nothing to compare with"
assert_eq "$(git -C "$D" ls-files laptop | wc -l)" 1 "one file committed"
echo other > "$D/unrelated"; git -C "$D" add unrelated
laptop; put sys/class/net/lan0/speed 100; put sys/power/suspend_stats/success 2; sleep 1; check PARTNER=
assert_eq "$rc" 1 "slower after a suspend: fails, also if the other side says nothing"
assert_contains "$OUT" "100 Mbit/s, 1000 are possible; suspended 2 times" "both speeds and the suspends"
assert_contains "$OUT" "https://lore.kernel.org/r/20261223024427" "known reason with link"
assert_eq "$(git -C "$D" diff --cached --name-only)" unrelated "other staged files are not committed"
laptop; rm "$F"/sys/bus/pci/drivers/nvme/n1; sleep 1; check
assert_contains "$(section 'NEW failures')" "nvme-driver: 1 devices use nvme, before 2" "one disk less"
assert_contains "$(section 'Fixed since')" "ethernet-speed" "fixed"

begin_test "a kernel report fails, and no personal data is stored"
laptop
echo "BUG: KASAN: x on $HOST 00:11:22:aa:bb:cc 192.0.2.77 2001:db8:1:2::77 fe80::1:2:3:4" > "$T/klog"
sleep 1; check
assert_eq "$rc" 1 "exit code"; assert_contains "$OUT" "kernel-log: 1 reports" "found"
stored=$(cat "$D"/laptop/*.txt)
for w in "$HOST" 00:11:22 192.0.2. 2001:db8 fe80:; do assert_not_contains "$stored" "$w" "not stored: ${w/$HOST/host name}"; done
: > "$T/klog"; laptop; check NO_STORE=1
assert_contains "$(section 'Not tested')" "kernel-log" "an unreadable log is not a pass"

# ── lkml-scan ─────────────────────────────────────────────────────────────────

begin_test "lkml-scan shows patches for our hardware"
mkdir -p "$T/mail/L/new"; n=0
for s in 'wifi: mt76: mt7921: fix a' 'wifi: ath12k: not ours' 'ALSA: hda/realtek: Add quirk for another laptop' \
         'net: stmmac: fix b' 'net: stmmac: sun8i: other board' 'nvmem: not a disk'; do
    n=$((n + 1)); printf 'Subject: [PATCH] %s\nDate: %s\n\n' "$s" "$(LC_ALL=C date -R)" > "$T/mail/L/new/$n"
done
run env LKML_MAILDIRS="$T/mail/L" "$REPO/scripts/lkml-scan.sh"
assert_eq "$rc" 0 "exit code"
hw=$(section 'Your hardware')
assert_contains "$hw" "Wi-Fi (check: wifi)" "device and check"
assert_contains "$hw" "mt7921: fix a" "patch title"
assert_contains "$hw" "Ethernet (no check)" "board: no check yet"
for w in ath12k quirk sun8i nvmem; do assert_not_contains "$hw" "$w" "not ours: $w"; done

begin_test "the lists are complete"
for f in laptop vf2; do
    bad=$(grep -vE '^(#|$)' "$REPO/tests/hw/$f.txt" | awk -F' *; *' 'NF != 4 || $4 == ""' || true)
    assert_eq "$bad" "" "$f.txt: four fields in every line"
done
src=$(cat "$REPO/scripts/laptop-check.sh")
while IFS='|' read -r name _; do
    name=${name%% *}; [[ -z $name || $name == \#* || $name == *-driver ]] && continue
    assert_contains "$src" "$name:" "known.txt: $name exists"
done < "$REPO/tests/hw/known.txt"

finish
