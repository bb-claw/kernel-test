#!/bin/bash
# Capture serial output from a real board; equivalent of lib/vm.sh for hardware.
# Usage: board.sh <config> <arch>
# Env:   BUILD_DIR  TIMEOUT  BOARD_TTY (default /dev/ttyUSB0)
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/lib/common.sh"

CONFIG=${1:?usage: board.sh <config> <arch>}
ARCH=${2:?usage: board.sh <config> <arch>}

require_env BUILD_DIR TIMEOUT

BOARD_TTY=${BOARD_TTY:-/dev/ttyUSB0}
OUT_DIR="$BUILD_DIR/$CONFIG-$ARCH"
DMESG_FILE="$OUT_DIR/dmesg.txt"
STATUS_FILE="$OUT_DIR/vm.status"

mkdir -p "$OUT_DIR"
rm -f "$DMESG_FILE"

[[ -e "$BOARD_TTY" ]] || die "BOARD_TTY=$BOARD_TTY does not exist — is the USB-UART dongle connected?"
[[ -c "$BOARD_TTY" ]] \
    || warn "BOARD_TTY=$BOARD_TTY is not a character device — proceeding (may be a socat pty symlink)"

# port_users <device> — print "name (PID n)" for each process that has the device open.
# Reads /proc, so it sees this user's processes only (all of them as root).
# Pseudo-terminals are left out: socat, which provides one, keeps it open itself.
port_users() {
    local dev pid
    dev=$(readlink -f "$1")
    [[ $dev != /dev/pts/* ]] || return 0
    { find /proc/[0-9]*/fd -lname "$dev" 2>/dev/null || true; } | cut -d/ -f3 | sort -un \
        | while read -r pid; do
            printf '%s (PID %s)\n' "$(cat "/proc/$pid/comm" 2>/dev/null || echo '?')" "$pid"
        done
}

# A second reader takes part of the board's output: test results get lost, and the run can
# still end with PASS. Checked before the board is reset.
PORT_USERS=$(port_users "$BOARD_TTY" | paste -sd, | sed 's/,/, /g')
if [[ -n $PORT_USERS ]]; then
    rm -f "$STATUS_FILE"    # an old result must not pass for this run
    die "$BOARD_TTY is in use by $PORT_USERS — close it first (picocom: Ctrl-A, Ctrl-X)"
fi

# ── board_reset: Shelly power cycle (optional) or CH340 USB relay pulse ───────
# With HW_SHELLY set, lib/shelly.sh cuts the board's power; a failure stops the run, because
# the board would go on with an old boot. Without HW_SHELLY the relay is used:
# Pulses the relay connected to the board's RST pin via HW_RELAY device.
# CH340-based relay protocol: relay-1 ON = 0xa0 0x01 0x01 0xa2
#                              relay-1 OFF = 0xa0 0x01 0x00 0xa1
# HW_RELAY defaults to /dev/vf2-relay (stable udev symlink from make hw-bootstrap).
# Falls back to a manual-reset warning when the device is absent.
board_reset() {
    if [[ -n "${HW_SHELLY:-}" ]]; then
        if ! "$REPO_ROOT/lib/shelly.sh"; then
            rm -f "$STATUS_FILE"    # an old result must not pass for this run
            die "board_reset: no power cycle, board test not started"
        fi
        return 0
    fi
    local relay="${HW_RELAY:-/dev/vf2-relay}"
    if [[ ! -e "$relay" ]]; then
        warn "board_reset: $relay not found — reset the board manually"
        warn "  Run 'make hw-bootstrap' to install the udev rule, then replug the USB relay"
        return 0
    fi
    if [[ ! -w "$relay" ]]; then
        warn "board_reset: $relay not writable — check udev rule and dialout/uucp group membership"
        warn "  Manual power-on required"
        return 0
    fi
    # Bail if relay and BOARD_TTY are the same device: writing CH340 relay bytes to the
    # UART sends protocol garbage to the board's serial RX and does not cut power.
    # Compare kernel major:minor (stat %t:%T) rather than realpath — two device nodes
    # can have different canonical paths yet refer to the same underlying char device.
    local relay_devno tty_devno
    relay_devno=$(stat -L -c '%t:%T' "$relay"          2>/dev/null || true)
    tty_devno=$(stat   -L -c '%t:%T' "${BOARD_TTY:-}"  2>/dev/null || true)
    if [[ -n "$relay_devno" && -n "$tty_devno" && "$relay_devno" == "$tty_devno" ]]; then
        warn "board_reset: relay ($relay) is the same device as BOARD_TTY — no separate power relay"
        warn "  Fix: set HW_RELAY_VID/HW_RELAY_PID in local.mk to match a dedicated relay device"
        warn "  Until then: power the board on manually before make hw-test"
        return 0
    fi
    info "board_reset: pulsing relay via $relay"
    if ! printf '\xa0\x01\x01\xa2' > "$relay"; then
        warn "board_reset: relay ON write failed — board may be stuck; manual reset required"
        return 0
    fi
    sleep 0.5
    if ! printf '\xa0\x01\x00\xa1' > "$relay"; then
        warn "board_reset: relay OFF write failed — RST pin may still be held; manual toggle required"
        return 0
    fi
    info "board_reset: relay pulsed — board is resetting"
}

# board_description <dmesg_file>
# Print "<machine model>[, booted via U-Boot/TFTP]" for the report. The text comes from
# the serial line and ends up in summary.html, so keep only plain characters.
board_description() {
    local file="$1" model
    model=$(sed -n '/^\[ *[0-9.]*\] Machine model: /{s/^.*Machine model: //p;q;}' "$file" 2>/dev/null \
        | tr -cd 'A-Za-z0-9 ._,:/()+-' || true)
    [[ -n $model ]] || model='unknown board (no machine model in the boot log)'
    if grep -qF 'TFTP from server' "$file" 2>/dev/null; then
        model+=', booted via U-Boot/TFTP'
    fi
    printf '%s\n' "$model"
}

# check_booted_kernel <dmesg_file> <kernel_image>
# Fail the run when the board booted another kernel than the one built here, e.g. because the
# TFTP server serves another directory than TFTP_DIR. The version line of the boot log contains
# the build time and is stored unchanged in an uncompressed Image, so it identifies the build.
# Sets BOOT_STATUS and FAIL_REASON; call after determine_boot_status.
check_booted_kernel() {
    local dmesg_file="$1" image="$2" banners line booted built
    banners=$(tr -d '\r' < "$dmesg_file" 2>/dev/null \
        | sed -n 's/^\[ *[0-9.]*\] \(Linux version .*\)$/\1/p' || true)
    [[ -n $banners ]] || { warn "Booted kernel not checked: no version line in the boot log"; return 0; }
    if [[ ! -f $image || $image == *bzImage ]]; then
        warn "Booted kernel not checked: no uncompressed kernel image at $image"
        return 0
    fi
    # 001_print-dmesg prints the line again, so one copy damaged on the serial line does no harm.
    while IFS= read -r line; do
        if grep -qaF -- "$line" "$image"; then
            info "Booted kernel is the one built here"
            return 0
        fi
    done <<< "$banners"

    # Ends up in vm.status and the HTML report: keep only plain characters.
    booted=$(sed -n '1s/^Linux version \([^ ]*\).*\(#.*\)$/\1 (\2)/p' <<< "$banners" | tr -cd 'A-Za-z0-9 ._:#()+-')
    built=$(grep -aom1 'Linux version [^ ]*' "$image" | head -n 1 | tr -cd 'A-Za-z0-9 ._+-' || true)
    BOOT_STATUS=FAIL
    # shellcheck disable=SC2034  # read by write_run_status in common.sh
    FAIL_REASON="Wrong kernel: board booted ${booted:-an unknown version}, built here: ${built#Linux version } - does the TFTP server serve TFTP_DIR?"
}

# ── Capture backend selection ─────────────────────────────────────────────────
# Prefer the C binary (proper termios: O_NOCTTY, tcflush, fdatasync, binary-safe).
# Fall back to Bash stty+read when the binary is absent (e.g. make bootstrap not run).
SERIAL_CAPTURE="${SERIAL_CAPTURE:-$REPO_ROOT/tests/programs/serial-capture/bin/serial-capture}"

board_reset

VM_START_TIME=$(date -u +%Y-%m-%dT%H:%M:%SZ)
VM_START_EPOCH=$(date -u +%s)
TIMED_OUT=0
PRE_BOOT_TIMEOUT=${HW_PRE_BOOT_TIMEOUT:-90}
DEADLINE=$(( VM_START_EPOCH + TIMEOUT ))  # Bash fallback path uses this directly

if [[ -x "$SERIAL_CAPTURE" ]]; then
    info "Capturing serial from $BOARD_TTY via serial-capture → $DMESG_FILE"
    info "(pre-boot: up to ${PRE_BOOT_TIMEOUT}s for U-Boot; test run: ${TIMEOUT}s)"

    CAPTURE_PID=''
    cleanup_capture() { [[ -n ${CAPTURE_PID:-} ]] && kill "$CAPTURE_PID" 2>/dev/null || true; }
    trap cleanup_capture EXIT

    "$SERIAL_CAPTURE" "$BOARD_TTY" 115200 "$DMESG_FILE" &
    CAPTURE_PID=$!

    # Phase 1: wait for U-Boot banner; record its line number in the capture file.
    # The boot sequence is: tests → TEST_DONE → reboot → U-Boot → kernel → tests.
    # So U-Boot may appear AFTER a TEST_DONE from a partial capture already in the file.
    # Pattern 'U-Boot (SPL )?20[0-9]{2}\.' matches the version string (e.g. "U-Boot SPL 2025.01-3")
    # but not generic "U-Boot" strings that can appear in kernel log messages.
    PRE_BOOT_DEADLINE=$(( VM_START_EPOCH + PRE_BOOT_TIMEOUT ))
    UBOOT_LINE=''
    MONITOR_LINE=0
    while true; do
        UBOOT_LINE=$(grep -m 1 -n -E 'U-Boot (SPL )?20[0-9]{2}\.' "$DMESG_FILE" 2>/dev/null | cut -d: -f1 || true)
        [[ -n "$UBOOT_LINE" ]] && break

        # Show TFTP/PXE download progress and detect boot failures
        current_line=0
        [[ -s "$DMESG_FILE" ]] && current_line=$(wc -l < "$DMESG_FILE")
        if [[ $current_line -gt $MONITOR_LINE ]]; then
            while IFS= read -r bline; do
                if grep -qE 'Retry count exceeded|Aborting!|No FDT' <<< "$bline"; then
                    warn "board: $bline"
                elif grep -qE "TFTP from server|Filename '|Bytes transferred|DHCP client bound|PXE:" <<< "$bline"; then
                    info "board: $bline"
                fi
            done < <(sed -n "$((MONITOR_LINE + 1)),${current_line}p" "$DMESG_FILE" 2>/dev/null || true)
            MONITOR_LINE=$current_line
        fi

        remaining=$(( PRE_BOOT_DEADLINE - $(date -u +%s) ))
        if [[ $remaining -le 0 ]]; then
            warn "U-Boot not detected within ${PRE_BOOT_TIMEOUT}s — is the board powered on?"
            TIMED_OUT=1; break
        fi
        sleep 0.5
    done

    # Phase 2: wait for TEST_DONE that appears AFTER the U-Boot line.
    # A TEST_DONE before UBOOT_LINE belongs to a prior partial run and must be ignored.
    if [[ $TIMED_OUT -eq 0 ]]; then
        DEADLINE=$(( $(date -u +%s) + TIMEOUT ))
        info "U-Boot detected (line ${UBOOT_LINE}) — test timeout: ${TIMEOUT}s"
        ANNOUNCED_START=0
        PHASE2_REBOOTS=0
        TAIL_FROM=$(( UBOOT_LINE + 1 ))
        while true; do
            remaining=$(( DEADLINE - $(date -u +%s) ))
            if [[ $remaining -le 0 ]]; then TIMED_OUT=1; break; fi
            # Read once from the anchor; reuse for all three pattern checks below.
            tail_out=$(tail -n +"$TAIL_FROM" "$DMESG_FILE" 2>/dev/null || true)
            if grep -qF 'TEST_DONE' <<< "$tail_out"; then
                break
            fi
            # Relay board-side "kernel-test: starting N tests" to host stdout (once per boot)
            if [[ $ANNOUNCED_START -eq 0 ]]; then
                START_MSG=$(grep -m 1 'kernel-test: starting' <<< "$tail_out" || true)
                if [[ -n "$START_MSG" ]]; then
                    info "board: $START_MSG"
                    ANNOUNCED_START=1
                fi
            fi
            # Detect board reboot before tests start (TFTP failure retry, early panic, etc.).
            # Guards:
            #   ANNOUNCED_START=0 — once tests start, the next U-Boot is the normal
            #     post-test reboot; TEST_DONE check above should catch it first.
            #   NEXT_UBOOT > 50 lines — the SPL→main transition ("U-Boot SPL ..." then
            #     "U-Boot ..." 5 lines later) both match the pattern; the line threshold
            #     distinguishes a genuine new boot (hundreds of lines away) from SPL→main.
            if [[ $PHASE2_REBOOTS -lt 3 && $ANNOUNCED_START -eq 0 ]]; then
                NEXT_UBOOT=$(grep -m 1 -n -E 'U-Boot (SPL )?20[0-9]{2}\.' <<< "$tail_out" \
                    | cut -d: -f1 || true)
                if [[ -n "$NEXT_UBOOT" && $NEXT_UBOOT -gt 50 ]]; then
                    UBOOT_LINE=$(( UBOOT_LINE + NEXT_UBOOT ))
                    TAIL_FROM=$(( UBOOT_LINE + 1 ))
                    warn "board: reboot detected before tests started — re-anchoring to line ${UBOOT_LINE}; timeout reset"
                    DEADLINE=$(( $(date -u +%s) + TIMEOUT ))
                    PHASE2_REBOOTS=$(( PHASE2_REBOOTS + 1 ))
                fi
            fi
            sleep 0.5
        done
    fi

    kill "$CAPTURE_PID" 2>/dev/null || true
    wait "$CAPTURE_PID" 2>/dev/null || true
    CAPTURE_PID=''

    # Trim pre-anchor content: discard everything before UBOOT_LINE so that
    # parse_serial_output only counts TEST PASS/FAIL from the current boot.
    # Without this, a prior run's markers in the same capture file are counted twice.
    if [[ -n "$UBOOT_LINE" && "$UBOOT_LINE" -gt 1 ]]; then
        tail -n +"$UBOOT_LINE" "$DMESG_FILE" > "${DMESG_FILE}.trimmed" \
            && mv "${DMESG_FILE}.trimmed" "$DMESG_FILE"
    fi
else
    warn "serial-capture binary absent — using Bash read fallback (run: make bootstrap)"

    # stty on a socat pty silently accepts the call (baud rate is a no-op on ptys).
    if ! stty -F "$BOARD_TTY" 115200 cs8 -cstopb -parenb -crtscts raw -echo 2>/dev/null; then
        warn "stty: could not configure $BOARD_TTY — is the USB-UART dongle connected?"
    fi

    # Open TTY for read+write; write side kept for Phase 6 U-Boot command sending.
    exec 3<>"$BOARD_TTY"
    info "Capturing serial from $BOARD_TTY (Bash fallback, timeout: ${TIMEOUT}s) → $DMESG_FILE"

    while true; do
        remaining=$(( DEADLINE - $(date -u +%s) ))
        if [[ $remaining -le 0 ]]; then TIMED_OUT=1; break; fi
        read_limit=$(( remaining < 5 ? remaining : 5 ))
        if ! IFS= read -r -t "$read_limit" line <&3; then
            TIMED_OUT=1; break
        fi
        printf '%s\n' "$line" >> "$DMESG_FILE"
        [[ "$line" == *TEST_DONE* ]] && break
    done

    exec 3>&-
fi

VM_DURATION=$(( $(date -u +%s) - VM_START_EPOCH ))

# ── Parse, evaluate, record, and report ──────────────────────────────────────

parse_serial_output   "$DMESG_FILE"
determine_boot_status "$DMESG_FILE" 0 "$TIMED_OUT"
check_booted_kernel   "$DMESG_FILE" "$OUT_DIR/arch/$ARCH/boot/$(arch_kernel_image "$ARCH")"
write_run_status      "$STATUS_FILE" "$VM_START_TIME" "$VM_DURATION"
# Tells report.sh that this result comes from real hardware; vm.sh never writes it.
printf 'BOARD=%s\n' "$(board_description "$DMESG_FILE")" >> "$STATUS_FILE"

log_run_result "$CONFIG / $ARCH (board: $BOARD_TTY)" || true

# Mirror vm.sh exit behavior: non-zero on any boot/test failure.
if [[ "$BOOT_STATUS" != PASS ]] || [[ $(( FAIL_COUNT + KUNIT_FAIL )) -gt 0 ]]; then
    exit 1
fi
