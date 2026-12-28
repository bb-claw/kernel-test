#!/bin/bash
# Power-cycle the test board through a Shelly plug or relay (optional, KT-018).
# Usage: shelly.sh        (called by lib/board.sh and make hw-power-cycle)
# Env:   HW_SHELLY           host[:port] of the Shelly; required here
#        HW_SHELLY_ID        output number (default 0)
#        HW_SHELLY_OFF_SECS  seconds without power, 3-60 (default 5)
#        HW_SHELLY_NETRC     netrc file with the login; only if the Shelly has a password
#
# One request switches off and tells the Shelly to switch on again by itself, so the board
# never stays off because this host or its network went away. Returns while the power is
# still off: the serial capture then misses the old system and sees the whole new boot.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO_ROOT/lib/common.sh"

HOST=${HW_SHELLY:-}
ID=${HW_SHELLY_ID:-0}
OFF_SECS=${HW_SHELLY_OFF_SECS:-5}
NETRC=${HW_SHELLY_NETRC:-}

[[ -n $HOST ]] || die "HW_SHELLY is not set — set it to the address of the Shelly, e.g. in local.mk"
[[ $HOST =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || die "HW_SHELLY='$HOST' must be a host name or IPv4 address, without http://"
[[ $ID =~ ^[0-9]$ ]] || die "HW_SHELLY_ID='$ID' must be one digit"
[[ $OFF_SECS =~ ^[1-9][0-9]?$ ]] && (( OFF_SECS >= 3 && OFF_SECS <= 60 )) \
    || die "HW_SHELLY_OFF_SECS='$OFF_SECS' must be between 3 and 60"
command -v curl > /dev/null || die "curl not found — cannot reach the Shelly"

CURL=(curl -fsS --noproxy '*' --connect-timeout 5 --max-time 10)
if [[ -n $NETRC ]]; then
    [[ -r $NETRC ]] || die "HW_SHELLY_NETRC=$NETRC is not readable"
    CURL+=(--anyauth --netrc-file "$NETRC")
fi

# /shelly needs no login on any generation. Gen1 has no "gen" field.
device=$("${CURL[@]}" "http://$HOST/shelly") \
    || die "Shelly at $HOST does not answer — is this host in the same network? (HW_SHELLY= runs without it)"
if grep -qE '"gen": *[2-9]' <<< "$device"; then
    off_url="http://$HOST/rpc/Switch.Set?id=$ID&on=false&toggle_after=$OFF_SECS"
    state_url="http://$HOST/rpc/Switch.GetStatus?id=$ID"
    off_pattern='"output": *false'
elif grep -qE '"type": *"' <<< "$device"; then
    off_url="http://$HOST/relay/$ID?turn=off&timer=$OFF_SECS"
    state_url="http://$HOST/relay/$ID"
    off_pattern='"ison": *false'
else
    die "The device at $HOST is not a Shelly"
fi

"${CURL[@]}" "$off_url" > /dev/null \
    || die "Shelly at $HOST refused to switch output $ID — wrong output, or a login is needed (HW_SHELLY_NETRC)"
state=$("${CURL[@]}" "$state_url") || die "Shelly at $HOST does not report the state of output $ID"
grep -qE "$off_pattern" <<< "$state" || die "Shelly at $HOST did not switch output $ID off"

info "Shelly $HOST: board power is off, back on after ${OFF_SECS}s"
sleep 1     # the old system must be dead before the serial capture starts
