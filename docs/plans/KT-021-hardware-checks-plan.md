# KT-021 — hardware-checks: plan

**Story**: [`docs/stories/KT-021-hardware-checks.md`](../stories/KT-021-hardware-checks.md)
**Branch**: `feat/KT-021-hardware-checks`
**Status**: part 1 done (scan and laptop), part 2 open (board)

## Situation

- `make hw` runs the VM tests on the VF2: 52 of 52 pass on 7.3.11-rc1 (2026-12-28). Apart from the watchdog they test the
  kernel core. Ethernet, SD card, PCIe and USB start, but nothing checks that, and nothing sends data.
- On the laptop there is only `make dmesg`. It collects the kernel log and does not test a device.
- The lists had 4829 different patches from 17 to 31 December. `make lkml-scan` does not show which are for our hardware.

## What the lists have for our hardware (17 to 31 December 2026)

### Laptop

| # | Patch | Does it concern us? | Check |
|---|---|---|---|
| 1 | [r8169: 100 Mbit/s instead of 1 Gbit/s after suspend](https://lore.kernel.org/r/20261223024427.8663-1-kernel@fyffe.ca) | Probably from 7.4 on: our Ethernet uses this driver, 7.4-rc7 has the changed code, 7.3.10 does not. Seen by the author with Wake-on-LAN off | speed compared with the check before the laptop was suspended by its user |
| 2 | [mt7921: use-after-free when the access point changes its channel](https://lore.kernel.org/r/20261225023530.75263-1-cnfourt@gmail.com) | Yes, since 7.0. The author has no such hardware and only compiled the fix | Wi-Fi works, no kernel report. Provoking the bug needs KASAN and control over the access point |
| 3 | [amd-pstate: CPU stays at the highest frequency](https://lore.kernel.org/r/20261228205905.23305-3-farrukh13hasan31@gmail.com) | Same driver; depends on the BIOS, reported for another laptop | lowest frequency is below the highest |
| 4 | [uvcvideo: possible deadlock](https://lore.kernel.org/r/20261217153434.3949054-1-xyangxi5@gmail.com) | Same driver | camera is there; the deadlock itself is not tested |
| 5 | [iommu/amd: DMA fails on Cezanne](https://lore.kernel.org/r/20261221171316.1184659-338-sashal@kernel.org) | Our CPU, but only with the v2 page table format; the fix is in 7.4-rc7 | none: provoking it could damage data on the disk |

### VisionFive 2

| # | Patch | Does it concern us? | Check |
|---|---|---|---|
| 1 | [stmmac: last bytes of large packets are wrong](https://lore.kernel.org/r/20261221184837.3003136-3-wens@kernel.org) | Probably: 7.3.10 and 7.4-rc7 have the faulty value, and the board reports hardware version 5.2 like one of the affected boards | large packets (MTU 8162), compare the data |
| 2 | [dw_mmc: a read error resets the SD card](https://lore.kernel.org/r/20261220084753.5727-1-prachodaysutar7@gmail.com) | Same driver; needs a read error, which we cannot provoke | read from the card, if there is one |
| 3 | [riscv PMU: counters after an overflow](https://lore.kernel.org/r/20261231094534.8784-9-zhangzhanpeng.jasper@bytedance.com) | Same driver; patches in review | count and sample at the same time, results plausible |
| 4 | [RTC driver, version 4](https://lore.kernel.org/r/20261219155654.97927-3-oo.hehir@gmail.com) | New driver, not merged | clock exists and counts; `skip:` until it is merged |
| 5 | [cdns3: sleeping while holding a lock](https://lore.kernel.org/r/20261218035837.1345-1-xyangxi5@gmail.com) | Only after suspend, which the board tests do not use | none |

HDMI and power domain patches need a monitor or a driver that fails to start, so they get no check.

## Checks

### Board: `tests/custom/570_hw-vf2.sh`

First guard: the device tree says `starfive,visionfive-2`; otherwise `skip:`. So it is silent in QEMU.

| Device | Check | Needs |
|---|---|---|
| All | each driver on the list has bound its device | — |
| Ethernet | load a file over TFTP from the laptop, compare the checksum | network cable (always there: the board boots over it) |
| Ethernet, large packets | the same with MTU 8162 on both sides, compare the data | the laptop's MTU changed by hand once |
| SD card | read 64 MiB twice, same checksum; never mounted, never written | card (there is one) |
| PCIe and USB | link is up, USB controller and hub found | — |
| Random numbers | `rng_current` is the JH7110 device, 512 bytes differ from the next 512 | — |
| Temperature | between 10 and 100 °C | `CONFIG_SENSORS_SFCTEMP=y`, today a module |
| CPU frequency | more than one step, a change takes effect | — |
| Performance counters | cycles and instructions are not 0 and grow with the work | — |
| RTC | time goes forward by 2 s in 2 s | the driver, not merged yet |

### Laptop: `scripts/laptop-check.sh`

| Device | Check without root |
|---|---|
| All | each driver on the list has bound its device; new or missing devices since the last kernel |
| Wi-Fi | connected, the gateway answers |
| Ethernet | speed equals the highest speed both sides offer (`ethtool`), or the speed of the last check; no cable: `skip:` |
| NVMe | both disks there; temperature readable |
| CPU | `amd-pstate` active, lowest frequency below the highest, temperature plausible |
| Battery, power supply, fans, clock | values readable and plausible |
| Sound, camera, Bluetooth, touchpad | device exists; nothing is recorded or played |
| KVM | `/dev/kvm` opens |
| Kernel log | no `BUG:`, `WARNING:` or lock report since boot, through `journalctl -k` |

The number of suspends since boot is part of the result (`/sys/power/suspend_stats`), also in the text of a slow Ethernet.
The other side still offers 1 Gbit/s when the bug shows, so no earlier check is needed to find it.

## Design decisions

- **One list per machine, `tests/hw/vf2.txt` and `tests/hw/laptop.txt`.** Format: `check ; device ; drivers ; words in patch titles`.
  The scan and the checks read the same list. The repo is public: the lists name chips and drivers, no model, no IDs.
- **The laptop is not a report of `make all`.** Its kernel was built in another clone, and there is no VM. Results go to
  `DATA_REPO/laptop/<date>-<kernel>.txt` with check names and values only, and are committed there. The data repo is public too, so a CI
  test feeds made-up names and addresses through the check and searches the result for them.
- **A device on the list that is missing is a failure.** With `skip:` a driver that no longer starts would look like a pass.
- **Never suspend the laptop** (decided by the maintainer, 2026-12-31). The check only looks whether its user did.
- **Not in `make focus-weekly`.** The weekly run must work unattended, without the board.

Rejected: finding the laptop's drivers automatically with `lsmod`. A driver that does not load would silently vanish from the list.

## Steps

1. The two lists and "Your hardware" in `make lkml-scan`.
2. `make laptop-check` without suspend. Run on 7.3.11-rc1, then on the next installed kernel, and compare.
3. `570_hw-vf2.sh` without large packets; `CONFIG_SENSORS_SFCTEMP=y` in `vf2config`. Run in QEMU (skip) and on the board.
4. Large packets on the board. **If the bug does not show on 7.3.11-rc1, the check stays, and the table above is corrected.**

Steps 1 and 2 are one PR, 3 and 4 the second.

## Scope

- `tests/hw/`, `scripts/lkml-scan.sh`, `scripts/laptop-check.sh`, `tests/custom/570_hw-vf2.sh`, `configs/vf2config.config`, `Makefile`
- `lib/board.sh` or `make hw-deploy` only for the file and checksum of the TFTP check
- `tests/ci/test-KT-021-hardware-checks.sh`, `README.md`, `CLAUDE.md`, `memory/`, `docs/CAPABILITIES.md`, `CHANGELOG.md`

No changes to: other profiles, `make focus`, `make install`, the network setup of the laptop.

## Risks

- **The Ethernet bug is only found by chance**: a cable must be connected, and the check must run before and after a suspend by the user.
- **The board boots from the TFTP folder of `kernel-test-stable-rc`.** In another clone set `TFTP_DIR`, or `make hw` stops with `Wrong kernel`.
- **The patches change.** The tables are a snapshot of 31 December; the scan shows the current state.

## Answered questions (2026-12-31)

1. Suspend: no, our tooling does not suspend the laptop.
2. The board has an SD card, and the test may read it.
3. The laptop's results go to `kernel-test-data`.

## Testing commands

```sh
bash tests/ci/test-KT-021-hardware-checks.sh   # fake mails, fake /sys, no real device, no suspend
make all NO_FETCH=1 CONFIGS=vf2config ARCHS=riscv   # QEMU: 570 prints skip
make hw BOARD_TTY=/dev/ttyUSB0
make laptop-check
```

## Shipping evidence (fill at pre-ship audit)

| Scenario (from story §8) | Evidence | Status |
|---|---|---|
| the scan shows patches for our hardware | CI test; run on the real mails of 14 days | ✅ |
| the devices of the board are tested | | ⬜ |
| a missing device is a failure | CI test removes each driver on the laptop's list once; board: open | partly |
| the board checks stay out of the VMs | | ⬜ |
| the laptop check changes nothing | CI test compares all files before and after, and fails on `sudo` or `rtcwake`; run on 7.3.11-rc1: 31 passed, 1 not tested (no cable) | ✅ |
| a slower network after suspend is found | CI test with made-up values; not seen on the real laptop | partly |
| results hold no personal data | CI test with made-up host name, MAC and IP addresses | ✅ |
