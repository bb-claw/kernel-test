---
id: KT-021
slug: hardware-checks
status: draft          # draft → ready → in-progress → shipped
created: 2026-12-31
owner: "@bboortz"
branch: "feat/KT-021-hardware-checks"
plan: "docs/plans/KT-021-hardware-checks-plan.md"
---

# KT-021 — test the drivers of the hardware we own

For the maintainer who has a VisionFive 2 (VF2) on the desk and runs every stable-rc on the own laptop. A VM has none of
these devices, so a broken network, Wi-Fi or suspend shows up by accident, days later. The kernel lists have patches for
exactly these drivers, but `make lkml-scan` puts them all into "drivers, other architectures". This story adds a list of
our own hardware to the scan, driver checks for the board, and driver checks for the laptop.

## 1. Who is the operator/user?

The maintainer, who has just booted a new kernel on the laptop or the board and wants to know if the hardware still works.

## 2. When does the story fire?

- Laptop: after the first boot into a newly installed kernel.
- Board: with every `make hw`.
- Scan: with every `make lkml-scan`, so also in the weekly run.

## 3. What does success look like?

- `make lkml-scan` has a section "Your hardware": patches for our drivers, per device, with our check or "no check".
- `make hw` tests the devices of the VF2 and fails if one is missing or does not work.
- `make laptop-check` says in about a minute which devices of the laptop work, and what changed since the last kernel.

## 4. How urgent?

- [ ] Critical (correctness, regression, security)
- [ ] High (workflow blocker, significant quality loss)
- [x] Normal: one bug on the lists hits the laptop's Ethernet since 7.4, one probably the board's; both are being fixed by others
- [ ] Low (nice-to-have, polish)

## 5. Happy path

```
make lkml-scan                          # now also: "Your hardware"
make hw BOARD_TTY=/dev/ttyUSB0          # as before, plus the device checks of the board
make laptop-check                       # the running kernel; no root, changes nothing
make laptop-check SUSPEND=1             # also one suspend and resume; asks first, needs sudo
```

Exit codes: 0 = pass, 1 = a check failed, 2 = nothing could be tested.

## 6. Edge cases / failure modes

- A device that worked with an earlier kernel is gone → failure, never `skip:`.
- A device is not plugged in (no network cable, no SD card) → `skip:` with the reason.
- The board checks run in QEMU → `skip:`, so `make vf2` stays green.
- `make laptop-check` runs on a distribution kernel → it works, and the result names the kernel.
- The kernel is tainted by the NVIDIA module → the result says so. Kernel developers do not accept reports from such a kernel.
- Suspend is asked for on battery, during a build or while a VM runs → refused with the reason.
- The laptop does not wake up → after the restart, the next `make laptop-check` reports the unfinished suspend as a failure.
- Known bugs fail, with reason and link, as decided for KT-020.

## 7. Out of scope

- Raspberry Pi 2: the first model is 32-bit ARM, which the harness does not build.
- Applying patches that are not merged, such as the RTC driver for the VF2. That is work in `~/git/linux-dev`.
- The NVIDIA card (closed driver), HDMI, sound quality, camera pictures, Bluetooth pairing.
- Writing to a disk or SD card, firmware updates, letting a watchdog reset the machine.
- Starting the laptop into another kernel, or a timer for the checks.
- Sending reports.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: the scan shows patches for our hardware
  Given a mail folder with a patch for the laptop's Wi-Fi and one for a driver we do not have
  When  make lkml-scan runs
  Then  "Your hardware" lists the first with its device and check
  And   does not list the second

Scenario: the devices of the board are tested
  Given a VF2 that boots over TFTP
  When  make hw runs
  Then  the report has a result for each device in the plan
  And   none of the checks that need no extra part is skipped

Scenario: a missing device is a failure
  Given a device that is on the hardware list
  When  its driver does not start
  Then  the check fails and names the device

Scenario: the board checks stay out of the VMs
  Given a VM of any profile
  When  the VM tests run
  Then  the board checks print "skip:"

Scenario: the laptop check changes nothing
  Given a running laptop
  When  make laptop-check runs without SUSPEND=1
  Then  it needs no root and changes no setting

Scenario: suspend needs a yes
  Given make laptop-check SUSPEND=1
  When  the maintainer does not answer "y"
  Then  the laptop stays on and the exit code is 2

Scenario: a slower network after suspend is found
  Given a connected network cable with a known speed
  When  the speed after resume is lower than before
  Then  the check fails and shows both speeds

Scenario: results hold no personal data
  Given a finished laptop check
  When  the result is stored in the data repo
  Then  it has no host name, serial number, MAC or IP address and no Wi-Fi name
```

## 9. Capabilities delivered or extended

Added to `docs/CAPABILITIES.md` together with their tests:

- NEW `cap.hw.board-device-checks` — `make hw` tests the devices of the VisionFive 2
- NEW `cap.hw.laptop-check` — tests the devices of the laptop on the running kernel
- EXT `cap.dev-cycle.lkml-scan` — shows patches for our own hardware

## References

- Plan: `docs/plans/KT-021-hardware-checks-plan.md`
- Acceptance test: `tests/ci/test-KT-021-hardware-checks.sh` (written with the implementation)
- Based on: [KT-020](KT-020-lkml-focus.md)
