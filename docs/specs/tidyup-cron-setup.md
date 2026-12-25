# Handoff: weekly `make tidyup` on a build host

**Audience:** homelab / build-host operator (applies equally to `hetzner.staging`).
**Goal:** keep the kernel-test git volume bounded automatically so the
`GitVolumeSpaceHigh` alert never fires again — without ever cold-wiping a warm
build or re-downloading the pinned BusyBox userland.
**Requires:** kernel-test clones at **v0.1.9+** (the release that introduced
`make tidyup` — KT-002). Verify with `grep -q '^tidyup:' Makefile` in a clone.

---

## 1. What `make tidyup` does (and does not)

`make tidyup` deletes **only regenerable** artifacts, and only those **older than
`TIDY_AGE_DAYS` (default 14)**:

| Reclaimed (regenerable) | Preserved (never touched) |
|---|---|
| `build/` per-(config×arch) trees | **BusyBox binaries** in `cache/` (pinned, slow to refetch) |
| `tftp/`, `bisect/`, `valgrind/` | `dmesg/`, `bug-hunt/` (non-regenerable records) |
| stale **local** `cache/` ccache objects | `reports/`, `configs/archive_*` |
| | the **shared ccache** (`~/git/kernel-test-ccache`) |

Because the cutoff is age-based, anything the last nightly run produced stays, so
the next build is still ccache-warm. It is therefore **safe to run at any time** —
the schedule below just picks a quiet window. `DRY_RUN=1` previews without
deleting.

> The shared ccache is bounded by its own `max_size` cap, **not** by `tidyup`.
> Set that cap once (step 4); a cache *hit* doesn't refresh an object's mtime, so
> age-sweeping it would evict hot objects.

---

## 2. Install the reclaim wrapper

Drop this at `/usr/local/bin/kernel-test-tidyup` (`chmod +x`). It runs `tidyup`
across every kernel-test clone under `$GIT_ROOT` and re-asserts the ccache cap.

```bash
#!/usr/bin/env bash
# Weekly reclaim across all kernel-test clones (KT-002 / docs/specs/tidyup-cron-setup.md).
# Safe: only removes regenerable build/scratch older than TIDY_AGE_DAYS; preserves
# BusyBox / dmesg / bug-hunt / reports and the shared ccache.
set -uo pipefail

GIT_ROOT="${GIT_ROOT:-$HOME/git}"
CCACHE_DIR_PATH="${CCACHE_DIR_PATH:-$GIT_ROOT/kernel-test-ccache}"
CCACHE_CAP="${CCACHE_CAP:-30G}"

log() { printf '%s %s\n' "$(date -Is)" "$*"; }
rc=0

for d in "$GIT_ROOT"/kernel-test*/; do
    [ -f "$d/Makefile" ] || continue                       # skips ccache/data dirs
    grep -q '^tidyup:' "$d/Makefile" || { log "skip $d (pre-v0.1.9: no tidyup target)"; continue; }
    log "tidyup: $d"
    make -C "$d" tidyup || { log "WARN: tidyup failed in $d"; rc=1; }
done

# Idempotent: lock in the shared-ccache cap and clean down to it.
if [ -d "$CCACHE_DIR_PATH" ]; then
    log "ccache cap -> $CCACHE_CAP ($CCACHE_DIR_PATH)"
    ccache -d "$CCACHE_DIR_PATH" -M "$CCACHE_CAP" >/dev/null 2>&1 || true
    ccache -d "$CCACHE_DIR_PATH" -c             >/dev/null 2>&1 || true
fi

log "done (rc=$rc)"
exit "$rc"
```

> **ccache gotcha:** `ccache -M`/`-c` act on `$CCACHE_DIR` (or `~/.cache/ccache`),
> **never the current directory** — the wrapper passes `-d` explicitly so it hits
> the shared cache, not an empty default one.

Smoke-test it before scheduling:

```sh
GIT_ROOT=$HOME/git make -C ~/git/kernel-test-mainline tidyup DRY_RUN=1   # preview one clone
/usr/local/bin/kernel-test-tidyup                                        # full run, once
```

---

## 3. Schedule it weekly

### Option A — systemd timer (recommended; logs via journal)

`/etc/systemd/system/kernel-test-tidyup.service`:

```ini
[Unit]
Description=Weekly kernel-test disk reclaim (make tidyup across clones)

[Service]
Type=oneshot
User=mainuser
Environment=GIT_ROOT=/home/mainuser/git
ExecStart=/usr/local/bin/kernel-test-tidyup
Nice=10
IOSchedulingClass=idle
```

`/etc/systemd/system/kernel-test-tidyup.timer`:

```ini
[Unit]
Description=Run kernel-test tidyup weekly

[Timer]
OnCalendar=Sun 04:00
Persistent=true
RandomizedDelaySec=30m

[Install]
WantedBy=timers.target
```

Enable:

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now kernel-test-tidyup.timer
systemctl list-timers kernel-test-tidyup.timer     # confirm next run
```

> Adjust `User=`, the `GIT_ROOT` path, and `OnCalendar` to the host. On homelab
> set them to that box's account and clone root. Pick a window **after** the
> nightly build cycle (tidyup is safe during it too, but off-peak is tidier).

### Option B — crontab (simpler, no root)

```sh
crontab -e
# weekly, Sundays 04:00
0 4 * * 0 GIT_ROOT=$HOME/git /usr/local/bin/kernel-test-tidyup >> "$HOME/kernel-test-tidyup.log" 2>&1
```

---

## 4. One-time: set the shared-ccache cap

The v0.1.9 default is 30 G, but an already-configured cache keeps its old cap
until re-set. Do this once (the wrapper then keeps re-asserting it):

```sh
ccache -d ~/git/kernel-test-ccache -M 30G
ccache -d ~/git/kernel-test-ccache -c
ccache -d ~/git/kernel-test-ccache -s | grep -i 'cache size'   # expect ~<=30G
```

Raise `CCACHE_CAP` (wrapper) / this value on hosts with ample disk.

---

## 5. Verify & observe

```sh
# after the first scheduled or manual run
journalctl -u kernel-test-tidyup.service --since '-1 week'   # systemd
tail -n 50 ~/kernel-test-tidyup.log                          # crontab
df -h /mnt/git-volume                                        # free space trend
```

Expected steady state: the git volume plateaus — each run reaps the heavy
build-only configs (`allmodconfig`, `randconfig`, `kunitrandconfig`, …) that fell
out of the nightly rotation, while boot configs built in the last 14 days stay.
`GitVolumeSpaceHigh` stays green.

---

## 6. Rollback

```sh
sudo systemctl disable --now kernel-test-tidyup.timer   # Option A
crontab -e                                              # Option B: remove the line
sudo rm -f /usr/local/bin/kernel-test-tidyup
```

Removing the schedule changes nothing already reclaimed; builds simply accumulate
again until the next manual `make tidyup`.

---

## 7. Tuning cheatsheet

| Want | Do |
|---|---|
| Keep artifacts longer | raise `TIDY_AGE_DAYS` (e.g. `make tidyup TIDY_AGE_DAYS=30`; set in the service `Environment=`) |
| Bigger/smaller ccache | set `CCACHE_CAP` in the wrapper / service env |
| Different clone root | set `GIT_ROOT` |
| Preview only | `make tidyup DRY_RUN=1` in any clone |
| More/less often | change `OnCalendar` / the cron schedule |

Reference: `lib/tidyup.sh`, `docs/stories/KT-002-tidyup-disk-reclaim.md`.
