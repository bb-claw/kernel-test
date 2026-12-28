---
id: KT-018
slug: shelly-power-cycle
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-28
owner: "@bb-claw"
branch: "feat/KT-018-shelly-power-cycle"
plan: "docs/plans/KT-018-shelly-power-cycle-plan.md"
---

# KT-018 — optional power cycle of the test board through a Shelly

For the maintainer who tests kernels on the VisionFive 2 and has to restart it by hand when it
hangs. A Shelly between the wall and the board's power supply can do that.

## 1. Who is the operator/user?

The maintainer running `make hw`, often without standing next to the board.

## 2. When does the story fire?

Before every board test, if `HW_SHELLY` is set. Or by hand with `make hw-power-cycle`.

## 3. What does success look like?

The board starts cold and the test runs, without a hand on the board. Without `HW_SHELLY`
everything works as before.

## 4. How urgent?

- [x] Normal (enhancement, new feature)

## 5. Happy path

```
echo 'HW_SHELLY := 192.168.33.1' >> local.mk
make hw-power-cycle     # board goes dark for 5 s, exit 0
make hw                 # build → deploy → power cycle → test → report
```

## 6. Edge cases / failure modes

- Shelly unreachable, wrong login, or it does not switch → the run stops with a clear message.
- The laptop or its network goes away after the request → the Shelly switches on by itself.
- `HW_SHELLY` set in `local.mk` and `make ci-test` → the board is not touched.

## 7. Out of scope

- Setting up the Shelly from a script (guide: `docs/specs/hw-shelly-setup.md`).
- Other smart plugs, Shelly cloud, power measurement.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: power cycle before a board test
  Given HW_SHELLY is set to a Gen1 or a newer Shelly
  When  the board test starts
  Then  one request switches the board off with an automatic switch-on
  And   the serial capture starts after that

Scenario: the Shelly fails
  Given HW_SHELLY is set and the Shelly does not answer or does not switch
  When  the board test starts
  Then  it stops with an error, and no old result remains

Scenario: optional
  Given HW_SHELLY is not set or empty
  When  the board test starts
  Then  no request is sent, and the relay or a manual reset is used as before

Scenario: CI tests leave the board alone
  Given HW_SHELLY is exported
  When  a CI test starts
  Then  it does not see HW_SHELLY
```

## 9. Capabilities delivered or extended

- NEW `cap.hw.power-cycle` — optional power cycle of the test board through a Shelly.

## References

- Plan: `docs/plans/KT-018-shelly-power-cycle-plan.md`
- Setup guide: `docs/specs/hw-shelly-setup.md`
- Acceptance test: `tests/ci/test-KT-018-shelly-power-cycle.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/205
- Capabilities: `docs/CAPABILITIES.md`
