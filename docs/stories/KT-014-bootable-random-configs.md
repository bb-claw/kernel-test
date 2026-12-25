---
id: KT-014
slug: bootable-random-configs
status: shipped            # draft → ready → in-progress → shipped
created: 2026-12-25
owner: "@bb-claw"
branch: "fix/KT-014-bootable-random-configs"
plan: "docs/plans/KT-014-bootable-random-configs-plan.md"
---

# KT-014 — random configs only fail for kernel reasons

For the maintainer who gets a FAIL from almost every full run. Of 19 full runs on the
build host in December 2026 one was green. Eight x86 kernels in them never booted, and
the kernel was not to blame for any of those.

## 1. Who is the operator/user?

The maintainer reading the report of a full run on a build host without KVM.

## 2. When does the story fire?

On every run with `rand500config` or `rand500nsconfig`.

## 3. What does success look like?

- A kernel built for the build host's own CPU boots in our VMs.
- Options that can never pass in our VMs are not picked, and the reason is written down.
- Options that trigger real kernel bugs are still picked.

## 4. How urgent?

- [x] Important: false failures hide the real ones.

## 5. Happy path

```
make all CONFIGS="rand500config rand500nsconfig"
# a FAIL in the report is worth a look
```

## 6. Edge cases / failure modes

- Host without `/dev/kvm` → same CPU features, only slower.
- Archived config with an excluded option → `make replay` and `make bisect` still use it.
- An option only fails on some architectures → excluded only there.

## 7. Out of scope

- Fixing the kernel bugs themselves.
- `randdefconfig`: it only switches options off and never picks new ones.
- `randconfig`: it is only built, never booted.

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: a kernel built for the host CPU boots
  Given a kernel with X86_NATIVE_CPU or MATOM
  When  it is booted with or without KVM
  Then  QEMU offers all CPU features it has

Scenario: options that cannot pass are not picked
  Given a random config that picked such an option
  When  the kernel is configured
  Then  the option is off

Scenario: options that find real bugs stay in
  Given an option that triggers a known kernel bug
  When  a random config picks it
  Then  it stays on
```

## 9. Capabilities delivered or extended

- NEW `cap.config.random-bootable` — random configs do not fail because of our VMs.

## References

- Plan: `docs/plans/KT-014-bootable-random-configs-plan.md`
- Acceptance test: `tests/ci/test-KT-014-bootable-random-configs.sh`
- PR: https://github.com/bb-claw/kernel-test/pull/186
- Capabilities: `docs/CAPABILITIES.md`
