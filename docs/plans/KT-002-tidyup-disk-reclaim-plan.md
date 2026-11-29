# KT-002 — tidyup-disk-reclaim: plan

**Story**: [`docs/stories/KT-002-tidyup-disk-reclaim.md`](../stories/KT-002-tidyup-disk-reclaim.md)
**Branch**: `feat/KT-002-tidyup-disk-reclaim`
**Status**: in-progress  # in-progress → shipped

---

## Situation

`build/` artifacts accumulate per `(config × arch)` and are never pruned; on an
actively-running host the build-only configs (`allmodconfig`, `randconfig`) drop
out of the nightly rotation and go stale (4-month-old dirs observed), while boot
configs refresh daily. Each clone also keeps a local `cache/` ccache fallback that
is dead weight once the shared `~/git/kernel-test-ccache` is active. The only
reclaim tool, `make clean`, also removes `cache/` — which is where the pinned
Toybox binaries live — forcing a re-download. On `hetzner.staging` this filled the
251 G git volume to 82 % and tripped `GitVolumeSpaceHigh` (< 20 % free).

Measured reclaim from a 14-day sweep: ~50 G on hetzner (49 of 316 build dirs
stale) and ~179 G on the local workstation; lowering the shared ccache cap
75 G → 30 G frees a further ~10 G on hetzner now and caps future growth.

---

## Problems to solve

1. **Unbounded `build/` growth** — nothing prunes stale per-combo build dirs.
2. **Stale local `cache/`** — dead ccache objects persist after the shared cache
   takes over.
3. **`make clean` deletes Toybox** — `rm -rf cache/` nukes the pinned binaries,
   forcing a slow re-download on the next build.
4. **ccache cap too high for tight disks** — 75 G combined footprint overruns the
   hetzner git volume.
5. **No cron-safe reclaim** — manual `clean` is all-or-nothing and cold-wipes.

---

## Goals

One-to-one with the story's Gherkin Scenarios.

1. `make tidyup` removes stale regenerable dirs, preserves Toybox + fresh builds.
2. `make tidyup DRY_RUN=1` previews with a reclaim total, deletes nothing.
3. With no shared ccache (`CCACHE_SHARED=0`), the local `cache/` is left intact.
4. The shared ccache cap is 30 G.

---

## Scope

Files / components changed:
- `lib/tidyup.sh` — **new**; age-filtered reclaim, Toybox-preserving, shared-aware.
- `Makefile` — new `tidyup` target + `.PHONY`; `TIDY_AGE_DAYS ?= 14`;
  `SHARED_CCACHE_MAX_SIZE ?= 30G` (replaces hard-coded 75 G); `CCACHE_SHARED`
  flag; `ccache-init` uses `SHARED_CCACHE_MAX_SIZE`; help text.
- `tests/ci/test-tidyup.sh` — **new**; acceptance test (4 scenarios).
- `tests/ci/test-ccache-config.sh`, `tests/ci/test-ccache-share.sh` — update
  75 G → 30 G assertions.
- `docs/CAPABILITIES.md`, `docs/stories/INDEX.md` — register cap + story row.
- `README.md`, `memory/project.md`, `memory/workflows.md` — document target +
  variables; update 75 G → 30 G.

No changes to: `make clean`/`distclean` semantics, `lib/build.sh` (it already
reads `CCACHE_MAX_SIZE` and re-persists the cap each build), report pipeline.

---

## Non-goals

- GC-ing or age-sweeping the shared ccache object store (own cap handles it).
- Pruning `reports/`, `bug-hunt/`, `dmesg/`, or `DATA_REPO` content (`bug-hunt/`
  findings and dated `dmesg/` snapshots are non-regenerable records, so both are
  excluded from the tidyup roots).
- Shipping the cron unit itself (documented; wired per host).

---

## Design decisions

### Age filter at the immediate-child level, not a blanket `find -mtime`

`find <root> -mindepth 1 -maxdepth 1 -mtime +N` prunes whole stale build/scratch
dirs without walking into the tree or touching source-controlled files. A blanket
sweep over a clone would hit old `docs/`, `configs/`, etc.

### Toybox excluded by name, never trusted to be recent

The pinned binaries are refreshed only when `make bootstrap` runs, so they are
usually older than any sensible cutoff. The `cache/` strip skips
`toybox-*` / `.toybox-*-version` unconditionally — this is the core invariant that
separates `tidyup` from `clean`.

### ccache bounded by cap, not age-swept

A ccache *hit* does not update an object's mtime, so an mtime sweep would evict
hot objects. `tidyup` therefore only prunes the stale *local* fallback (and only
when `CCACHE_SHARED=1`); the shared store is governed solely by `max_size`.

### `SHARED_CCACHE_MAX_SIZE` is a dedicated variable

`ccache-init` creates and configures the shared dir and must apply the shared cap
regardless of whether the dir exists at parse time (the `$(wildcard …)` branch is
empty on first init). A separate `SHARED_CCACHE_MAX_SIZE` decouples the cap from
the parse-time branch and keeps `ccache-init` idempotent at 30 G.

---

## Breaking changes

- [x] Yes — describe:
  - **make target changes**: new `make tidyup`; `make clean` help clarified
    (it deletes Toybox — use `tidyup` for routine reclaim). No behaviour change to
    `clean` itself.
  - **variable default changed**: shared ccache cap 75 G → 30 G
    (`SHARED_CCACHE_MAX_SIZE`, override in `local.mk`). Existing shared caches
    re-trim to 30 G on the next build (`build.sh` re-persists `max_size`) or on
    `make ccache-init`.

`README.md` and memory files updated in this PR.

---

## Rollout

- [x] `README.md` updated (new target + `TIDY_AGE_DAYS` + 30 G cap)
- [x] `memory/` files updated (`project.md`, `workflows.md`)
- [x] `docs/CAPABILITIES.md` updated (`cap.maint.tidyup`)
- [x] `docs/stories/INDEX.md` row added (`in-progress`)

---

## Testing commands

```sh
bash tests/ci/test-tidyup.sh        # 19 assertions, 4 scenarios
make ci-test                        # full Tier-2 suite (ccache tests updated)
make lint                           # shellcheck + context sizes + inventory
make dev-test                       # branch gate
```

---

## Shipping evidence (fill at pre-ship audit)

| Scenario | Evidence |
|---|---|
| reclaim stale, preserve Toybox + fresh | `tests/ci/test-tidyup.sh` §1 — 8 asserts pass |
| DRY_RUN previews, deletes nothing | `tests/ci/test-tidyup.sh` §2 — 2 asserts pass |
| local-only cache left intact | `tests/ci/test-tidyup.sh` §3 — 3 asserts pass |
| shared ccache cap 30G | `tests/ci/test-tidyup.sh` §4 + `test-ccache-share.sh` K4 |
