#!/bin/bash
# KT-018: optional power cycle of the test board through a Shelly. A fake curl plays the
# Shelly, so nothing is switched and no network is used.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"

tmpdir
T=$_LAST_TMPDIR
mkdir "$T/bin"
cat > "$T/bin/curl" <<'FAKE'
#!/bin/bash
url=${!#}
printf '%s\n' "$*" >> "$FAKE_DIR/args"
printf '%s\n' "${url#http://}" >> "$FAKE_DIR/urls"
case "$FAKE_KIND:$url" in
    down:*)                       exit 7 ;;
    other:*/shelly)               echo '<html>router</html>' ;;
    locked:*/shelly)              echo '{"gen":2,"auth_en":true}' ;;
    locked:*)                     exit 22 ;;
    gen1:*/shelly)                echo '{"type":"SHPLG-S","auth":false}' ;;
    gen1:*/relay/*)               echo '{"ison":false,"has_timer":true}' ;;
    gen2:*/shelly|stuck:*/shelly) echo '{"id":"shellyplusplugs-x","gen":2}' ;;
    gen2:*GetStatus*)             echo '{"id":0, "output":false}' ;;
    stuck:*GetStatus*)            echo '{"id":0, "output":true}' ;;
    gen2:*Switch.Set*|stuck:*Switch.Set*) echo '{"was_on":true}' ;;
    *)                            exit 22 ;;
esac
FAKE
printf '#!/bin/bash\nexit 0\n' > "$T/bin/sleep"
chmod +x "$T/bin/curl" "$T/bin/sleep"

# run <kind> <command...> — sets OUT, RC and URLS
run() {
    local kind=$1; shift
    rm -f "$T/urls" "$T/args"
    RC=0
    OUT=$(env PATH="$T/bin:$PATH" FAKE_DIR="$T" FAKE_KIND="$kind" "$@" 2>&1) || RC=$?
    URLS=$(cat "$T/urls" 2>/dev/null || true)
}
SHELLY="$REPO/lib/shelly.sh"

begin_test "gen2-power-cycle"
run gen2 HW_SHELLY=10.0.0.5 "$SHELLY"
assert_eq "$RC" 0 "exit 0"
assert_contains "$URLS" "10.0.0.5/rpc/Switch.Set?id=0&on=false&toggle_after=5" "off, with automatic on"
assert_not_contains "$URLS" "on=true" "no separate request for on"
assert_contains "$OUT" "back on after 5s" "says what happens"

begin_test "gen1-power-cycle"
run gen1 HW_SHELLY=10.0.0.5 HW_SHELLY_ID=1 HW_SHELLY_OFF_SECS=8 "$SHELLY"
assert_eq "$RC" 0 "exit 0"
assert_contains "$URLS" "10.0.0.5/relay/1?turn=off&timer=8" "off, with automatic on; output and time are used"

begin_test "login"
echo 'machine 10.0.0.5 login admin password not-a-real-one' > "$T/netrc"
run gen2 HW_SHELLY=10.0.0.5 HW_SHELLY_NETRC="$T/netrc" "$SHELLY"
assert_eq "$RC" 0 "exit 0"
assert_contains "$(cat "$T/args")" "--anyauth --netrc-file $T/netrc" "login comes from the file"
assert_not_contains "$(cat "$T/args")" "not-a-real-one" "password is not on the command line"
run gen2 HW_SHELLY=10.0.0.5 HW_SHELLY_NETRC="$T/absent" "$SHELLY"
assert_ne "$RC" 0 "missing file: exit non-zero"

begin_test "shelly-failures"
for c in "down:does not answer" "other:not a Shelly" "locked:HW_SHELLY_NETRC" "stuck:did not switch"; do
    run "${c%%:*}" HW_SHELLY=10.0.0.5 "$SHELLY"
    assert_ne "$RC" 0 "${c%%:*}: exit non-zero"
    assert_contains "$OUT" "${c#*:}" "${c%%:*}: clear message"
done

begin_test "bad-settings"
for s in HW_SHELLY= HW_SHELLY=http://10.0.0.5 HW_SHELLY_ID=x HW_SHELLY_OFF_SECS=2 HW_SHELLY_OFF_SECS=61 HW_SHELLY_OFF_SECS=08; do
    run gen2 HW_SHELLY=10.0.0.5 "$s" "$SHELLY"
    assert_ne "$RC" 0 "$s: exit non-zero"
    assert_eq "$URLS" "" "$s: nothing sent"
done

# A regular file stands in for the serial port, a fake program for the capture.
: > "$T/tty"
printf '#!/bin/bash\necho capture >> "$FAKE_DIR/urls"\nprintf "U-Boot 2025.01\\nTEST_DONE\\n" > "$3"\n' > "$T/capture"
chmod +x "$T/capture"
board() {
    local kind=$1; shift
    mkdir -p "$T/build/x-riscv"
    echo BOOT=PASS > "$T/build/x-riscv/vm.status"
    run "$kind" BUILD_DIR="$T/build" TIMEOUT=5 HW_PRE_BOOT_TIMEOUT=5 BOARD_TTY="$T/tty" \
        HW_RELAY="$T/no-relay" SERIAL_CAPTURE="$T/capture" "$@" "$REPO/lib/board.sh" x riscv
}

begin_test "board-run-uses-shelly"
board gen2 HW_SHELLY=10.0.0.5
assert_contains "$URLS" "toggle_after=5" "board is power-cycled"
assert_eq "$(tail -n 1 <<< "$URLS")" "capture" "serial capture starts after the power is off"
assert_not_contains "$OUT" "no-relay" "relay is not used"

begin_test "board-run-stops-without-power-cycle"
board down HW_SHELLY=10.0.0.5
assert_ne "$RC" 0 "exit non-zero"
assert_not_contains "$URLS" "capture" "no board test"
assert_eq "$(find "$T/build/x-riscv" -name vm.status)" "" "old result removed"

begin_test "optional"
board gen2
assert_eq "$URLS" "capture" "HW_SHELLY unset: no request, the test runs"
assert_contains "$OUT" "no-relay not found" "HW_SHELLY unset: relay path as before"
board gen2 HW_SHELLY=
assert_eq "$URLS" "capture" "HW_SHELLY empty: no request, the test runs"

begin_test "make-targets"
run gen2 make --no-print-directory -C "$REPO" hw-power-cycle HW_SHELLY=10.0.0.5
assert_eq "$RC" 0 "make hw-power-cycle: exit 0"
assert_contains "$URLS" "toggle_after=5" "make hw-power-cycle: switches the Shelly"
run gen2 make --no-print-directory -C "$REPO" hw-power-cycle HW_SHELLY=
assert_ne "$RC" 0 "make hw-power-cycle without HW_SHELLY: exit non-zero"
assert_contains "$OUT" "HW_SHELLY is not set" "clear message"

begin_test "ci-tests-never-switch-the-board"
# shellcheck disable=SC2016  # expanded by the inner shell
assert_eq "$(HW_SHELLY=10.0.0.5 bash -c '. "$1/tests/ci/lib.sh"; echo "[${HW_SHELLY:-}]"' _ "$REPO")" "[]" \
    "tests/ci/lib.sh drops an exported HW_SHELLY"

finish
