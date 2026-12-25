#!/bin/bash
# tidyup — reclaim regenerable disk space, safe to run on a cron.
#
# Deletes build artifacts and scratch directories whose contents the NEXT kernel
# build will not need, limited to entries older than TIDY_AGE_DAYS (default 14).
# Anything touched by a recent run stays, so the next build is always ccache-warm.
#
# Two invariants:
#   1. The pinned BusyBox binaries in cache/ (busybox-<arch> + busybox-<arch>.applets)
#      are ALWAYS preserved, regardless of age — they are slow to re-download and
#      the version is pinned.  'make clean' deletes them; 'make tidyup' never does.
#   2. The ccache object store is bounded by its own max_size cap (see ccache-init),
#      never age-swept here: a cache *hit* does not refresh an object's mtime, so an
#      mtime sweep would evict hot objects.  Only the stale *local* cache/ fallback
#      (dead weight once a shared ccache is active) is pruned.
#
# Env (all set by the Makefile 'tidyup' target):
#   TIDY_AGE_DAYS   age threshold in days (default 14)
#   DRY_RUN         1 = list what would be removed, delete nothing (default 0)
#   BUILD_DIR       build artifact root (default build)
#   CACHE_DIR       local ccache fallback / busybox store (default cache)
#   CCACHE_SHARED   1 = a shared ccache supersedes CACHE_DIR, so its stale object
#                   store is dead weight and may be pruned (default 0 = leave it)
set -euo pipefail

AGE_DAYS="${TIDY_AGE_DAYS:-14}"
DRY_RUN="${DRY_RUN:-0}"
BUILD_DIR="${BUILD_DIR:-build}"
CACHE_DIR="${CACHE_DIR:-cache}"
CCACHE_SHARED="${CCACHE_SHARED:-0}"

# Regenerable scratch roots: pruned at the immediate-child level so a single old
# build dir goes without taking the whole tree.  reports/, the config archives,
# bug-hunt/ and dmesg/ are intentionally absent — they are non-regenerable run
# artifacts (a bug-hunt findings file / a dated host-kernel dmesg snapshot cannot
# be reproduced) / committed to DATA_REPO.
ROOTS=("$BUILD_DIR" tftp bisect valgrind)

log() { printf '[tidyup] %s\n' "$*"; }

# Bytes used by a path; 0 if it vanished mid-run (race) or du is unavailable.
dir_bytes() { du -sb "$1" 2>/dev/null | cut -f1 || echo 0; }

human() { numfmt --to=iec "$1" 2>/dev/null || printf '%sB' "$1"; }

reclaimed=0

remove_entry() {   # $1 = path, $2 = note
    local path="$1" note="${2:-}" b
    b=$(dir_bytes "$path")
    reclaimed=$((reclaimed + b))
    if [[ "$DRY_RUN" == 1 ]]; then
        log "would remove  $path  ($(human "$b"))${note:+  $note}"
    else
        rm -rf "$path"
        log "removed       $path  ($(human "$b"))${note:+  $note}"
    fi
}

mode="DELETE"; [[ "$DRY_RUN" == 1 ]] && mode="DRY-RUN"
log "mode=$mode  age=>${AGE_DAYS}d  (BusyBox binaries always preserved)"

# ── 1. Regenerable scratch roots, age-filtered ───────────────────────────────
for root in "${ROOTS[@]}"; do
    [[ -d "$root" ]] || continue
    while IFS= read -r -d '' child; do
        remove_entry "$child"
    done < <(find "$root" -mindepth 1 -maxdepth 1 -mtime "+$AGE_DAYS" -print0 2>/dev/null)
done

# ── 2. Stale local ccache fallback — only when a shared ccache is active ──────
# Preserve the BusyBox binaries + command lists unconditionally (by name).
if [[ "$CCACHE_SHARED" == 1 && -d "$CACHE_DIR" ]]; then
    while IFS= read -r -d '' entry; do
        case "$(basename "$entry")" in
            busybox-*|.busybox.lock) continue ;;
        esac
        remove_entry "$entry" "(stale local ccache)"
    done < <(find "$CACHE_DIR" -mindepth 1 -maxdepth 1 -mtime "+$AGE_DAYS" -print0 2>/dev/null)
fi

# ── Summary ──────────────────────────────────────────────────────────────────
if [[ "$DRY_RUN" == 1 ]]; then
    log "would reclaim ~$(human "$reclaimed")  (re-run without DRY_RUN=1 to apply)"
else
    log "reclaimed ~$(human "$reclaimed")"
fi
