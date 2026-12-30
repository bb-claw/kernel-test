#!/bin/bash
# Toggle dev-test integration in .githooks/pre-push.
# Running once installs; running again removes. Per-machine opt-in.
set -euo pipefail

HOOK="$(git rev-parse --show-toplevel)/.githooks/pre-push"
MARKER='# dev-test-hook-begin'
END_MARKER='# dev-test-hook-end'
# The block goes in front of this line. Behind it the hook exits, so nothing would run.
ANCHOR='# ── Result ─'

if grep -qF "$MARKER" "$HOOK" 2>/dev/null; then
    # Remove the block
    sed -i "/$MARKER/,/$END_MARKER/d" "$HOOK"
    printf '[hook-dev-test] removed dev-test from pre-push\n'
    exit 0
fi

if ! grep -q "^$ANCHOR" "$HOOK"; then
    printf '[hook-dev-test] FAIL: no "%s" line in %s, nothing changed\n' "$ANCHOR" "$HOOK" >&2
    exit 1
fi

block=$(mktemp)
trap 'rm -f "$block"' EXIT
# dev-test takes minutes, so it runs only if the checks before it passed.
cat > "$block" <<'EOF'
# dev-test-hook-begin
# Installed by: make hook-dev-test  (remove by running make hook-dev-test again)
if [[ $rc -eq 0 ]]; then
    printf '[pre-push] running dev-test gate...\n'
    make -C "$REPO_ROOT" dev-test </dev/null || fail "dev-test"
fi
# dev-test-hook-end
EOF
n=$(grep -n -m1 "^$ANCHOR" "$HOOK" | cut -d: -f1)
sed -i "$((n - 1))r $block" "$HOOK"
printf '[hook-dev-test] installed dev-test in pre-push\n'
printf '[hook-dev-test] run again to remove\n'
