---
id: KT-002
slug: tidyup-disk-reclaim
status: shipped        # draft → ready → in-progress → shipped
created: 2026-11-29
owner: "@bb-claw"
branch: "feat/KT-002-tidyup-disk-reclaim"
plan: "docs/plans/KT-002-tidyup-disk-reclaim-plan.md"
---

# KT-002 — `make tidyup`: cron-safe disk reclaim that spares Toybox

For anyone running the harness across several sibling clones: `build/` directories
accumulate per `(config × arch)` and are never pruned, and each clone's local
`cache/` fallback keeps stale ccache objects long after the shared ccache
superseded it. On a disk-tight host (e.g. `hetzner.staging`, a 251 G git volume)
this fills the volume and trips the `GitVolumeSpaceHigh` monitor. Today the only
reclaim tool is `make clean`, which also `rm -rf cache/` — and the pinned Toybox
binaries live *inside* `cache/`, so every clean forces a slow re-download. This
story adds `make tidyup`: an age-filtered, Toybox-preserving reclaim safe to run
on a cron, plus lowers the shared ccache cap from 75 G to 30 G.

## 1. Who is the operator/user?

A maintainer running the harness on one or more clones, and/or a nightly cron on a
build host. They want disk kept bounded automatically, without a cold rebuild
penalty and without re-downloading the pinned userland each time.

## 2. When does the story fire?

- A build host's git volume crosses the low-free-space alert threshold, **or**
- a scheduled housekeeping job runs (e.g. weekly `make tidyup` per clone), **or**
- an operator wants to reclaim space between runs without nuking the warm cache.

## 3. What does success look like?

`make tidyup` removes regenerable `build/` and scratch dirs older than
`TIDY_AGE_DAYS` (default 14) plus the stale local `cache/` ccache objects, while
the four `cache/toybox-<arch>` binaries and their `.toybox-<arch>-version` stamps
**always survive** — even when older than the threshold. `DRY_RUN=1` previews with
a reclaim total and deletes nothing. The shared ccache cap is 30 G. Running it
never forces a Toybox re-download and never cold-wipes the shared ccache.

## 4. How urgent?

- [ ] Critical (correctness, regression, security)
- [x] High (workflow blocker: live disk-space alert on a build host)
- [ ] Normal (enhancement, new feature)
- [ ] Low (nice-to-have, polish)

## 5. Happy path

```sh
make tidyup DRY_RUN=1          # preview: lists stale dirs + "would reclaim ~N"
make tidyup                    # apply: deletes them, prints "reclaimed ~N"
make tidyup TIDY_AGE_DAYS=30   # more conservative cutoff
# exit 0; cache/toybox-* preserved; build/<fresh> preserved; build/<stale> gone
```

## 6. Edge cases / failure modes

- **Toybox older than the threshold** → preserved by name, not age (invariant).
- **No shared ccache (local `cache/` is the live cache)** → `cache/` ccache objects
  are left untouched (`CCACHE_SHARED=0`); only Toybox would ever be kept anyway.
- **A regenerable root is absent** (e.g. no `tftp/`) → skipped silently.
- **A path vanishes mid-run** (concurrent build) → byte count falls back to 0, no error.
- **reports/, config archives, bug-hunt/, dmesg/** → never touched (non-regenerable
  run artifacts — a bug-hunt findings file or a dated host dmesg snapshot cannot be
  reproduced / in DATA_REPO).

## 7. Out of scope

- Deleting or GC-ing the shared ccache object store (bounded by its own cap).
- Pruning `reports/`, `configs/archive_*`, `bug-hunt/`, `dmesg/`, or anything in
  `DATA_REPO` (bug-hunt findings and dated dmesg snapshots are non-regenerable records).
- Installing the cron job itself (documented; operator wires it per host).
- Changing `make clean` semantics (kept as the manual sledgehammer).

## 8. Acceptance criteria (Gherkin)

```gherkin
Scenario: reclaim stale regenerable dirs, preserve Toybox and fresh builds
  Given a clone with a 20-day-old build dir, stale local ccache objects, and
        Toybox binaries also aged 20 days
  When  the operator runs make tidyup with a shared ccache active
  Then  the stale build dir and ccache objects are removed
  And   the Toybox binaries and version stamps are preserved
  And   a build dir touched within 14 days is preserved

Scenario: DRY_RUN previews without deleting
  Given the same clone
  When  the operator runs make tidyup DRY_RUN=1
  Then  nothing is deleted
  And   a reclaim estimate is printed

Scenario: local-only cache is left intact
  Given a clone with no shared ccache (CCACHE_SHARED=0)
  When  the operator runs make tidyup
  Then  the local cache/ ccache objects are kept
  And   stale build dirs are still removed

Scenario: shared ccache cap is 30G
  Given the Makefile
  When  ccache-init configures the shared cache
  Then  max_size is 30G
```

## 9. Capabilities delivered or extended

- NEW `cap.maint.tidyup` — cron-safe, age-filtered disk reclaim that always
  preserves the pinned Toybox binaries and never wipes the shared ccache.

## References

- Plan: `docs/plans/KT-002-tidyup-disk-reclaim-plan.md`
- Acceptance test: `tests/ci/test-tidyup.sh`
- Capabilities: `docs/CAPABILITIES.md`
