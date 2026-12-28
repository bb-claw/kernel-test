#!/bin/bash
# lib/board.sh must stop when another program has the serial port open: both would get only
# part of the board's output. A regular file stands in for the port; no hardware needed.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

tmpdir
T=$_LAST_TMPDIR
mkdir -p "$T/build/x-riscv"
: > "$T/port"
ln -s port "$T/link"
printf '#!/bin/bash\ntouch "%s/captured"\nprintf "U-Boot 2025.01\\nTEST_DONE\\n" > "$3"\n' "$T" > "$T/capture"
chmod +x "$T/capture"

# board <port> — run board.sh; sets OUT and RC
board() {
    rm -f "$T/captured"
    echo BOOT=PASS > "$T/build/x-riscv/vm.status"
    RC=0
    OUT=$(HW_SHELLY='' BUILD_DIR="$T/build" TIMEOUT=5 HW_PRE_BOOT_TIMEOUT=5 BOARD_TTY="$1" \
        HW_RELAY="$T/no-relay" SERIAL_CAPTURE="$T/capture" "$REPO/lib/board.sh" x riscv 2>&1) || RC=$?
}

begin_test "port-busy"
sleep 60 9< "$T/port" &
holder=$!
for p in port link; do
    board "$T/$p"
    assert_ne "$RC" 0 "$p: exit non-zero"
    assert_contains "$OUT" "in use by sleep (PID $holder)" "$p: names the program"
    assert_not_contains "$OUT" "board_reset" "$p: stopped before the board reset"
    assert_eq "$(find "$T" -name captured -o -name vm.status)" "" "$p: no capture, old result removed"
done
kill "$holder"; wait "$holder" 2>/dev/null || true

begin_test "port-free"
board "$T/port"
assert_not_contains "$OUT" "in use by" "no false alarm"
assert_contains "$OUT" "board_reset" "board reset is reached"
assert_file_exists "$T/captured" "serial capture runs"

finish
