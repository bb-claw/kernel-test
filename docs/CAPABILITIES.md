# Capabilities

A capability (CAP) is a named, verifiable property of the kernel-test harness.
Every capability must have a bidirectional link: story §9 → here → acceptance test.

`make verify-traceability` enforces:
- Every CAP id referenced in a story §9 exists here.
- Every CAP here has a non-empty `Covered by` pointer to an existing test file.

## Format

```
### cap.area.name

One-line description of what this capability guarantees.

- **Delivered by**: KT-NNN (story slug)
- **Covered by**: `tests/ci/test_KT_NNN_<slug>.sh`
```

## Registry

<!-- Add capabilities below. Keep sorted by cap id. -->
<!-- Example entry (remove this comment and copy the Format block above):  -->
<!--                                                                        -->
<!-- ### cap.install.fast-copy                                              -->
<!-- bzImage-only copy to /boot without mkinitcpio/grub-mkconfig.          -->
<!-- - **Delivered by**: KT-001                                             -->
<!-- - **Covered by**: `tests/ci/test-install-fast.sh`                     -->

### cap.maint.tidyup

Cron-safe disk reclaim: `make tidyup` deletes regenerable `build/` and scratch
dirs older than `TIDY_AGE_DAYS` (default 14) plus the stale local `cache/` ccache
fallback, always preserving the pinned Toybox binaries and never wiping the shared
ccache object store (bounded by its own cap). `DRY_RUN=1` previews.

- **Delivered by:** KT-002 (tidyup-disk-reclaim)
- **Covered by:** `tests/ci/test-tidyup.sh`
