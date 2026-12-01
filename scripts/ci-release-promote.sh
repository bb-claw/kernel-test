#!/bin/sh
# SH-029 release promote — fast-forward dev → main and push the v<VERSION> tag.
#
# Extracted from the Makefile recipe and hardened in KT-004. The promote step
# pushes main DIRECTLY (not via a PR). If main's branch ruleset requires
# PR-only status checks (e.g. "lint → programs → ci-test", "resolve-pr") and
# the promote actor is not in the ruleset's bypass list, the push is rejected.
#
# Hardening guarantees (see docs/stories/KT-004-ci-release-promote-bypass.md):
#   - the tag is created only AFTER main is accepted remotely, so a rejected
#     push never strands a local tag that would block the next retry;
#   - a rejection is diagnosed with the concrete bypass-list remedy;
#   - the dev checkout is always restored on exit.
#
# Must run on `dev`. Mutates the working tree — CI only.
# REMOTE overridable (default: origin) for sandbox testing.
set -eu

REMOTE="${REMOTE:-origin}"

current=$(git branch --show-current)
[ "$current" = "dev" ] || { echo "ci-release-promote must run on 'dev', got '$current'"; exit 1; }
[ -f VERSION ] || { echo "VERSION file missing — cannot determine tag"; exit 1; }

version=$(tr -d '[:space:]' < VERSION)
tag="v$version"
echo "SH-029 promote: dev → main as $tag"

if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
    echo "ci-release-promote: tag $tag already exists — bump VERSION on dev before releasing"
    exit 1
fi

# Once we leave dev, always return to it (success, failure, or signal).
restore_dev() { git checkout -q dev 2>/dev/null || true; }

git fetch "$REMOTE" main
git checkout -q main
trap restore_dev EXIT INT TERM

if ! git merge --ff-only "$REMOTE/dev"; then
    echo "ci-release-promote: main is not a fast-forward of $REMOTE/dev — reconcile before releasing"
    exit 1
fi

# Push main FIRST; create and push the tag only once main is accepted, so a
# rejected push leaves no dangling local tag behind.
set +e
push_out=$(git push "$REMOTE" main 2>&1)
push_rc=$?
set -e
printf '%s\n' "$push_out"

if [ "$push_rc" -ne 0 ]; then
    if printf '%s' "$push_out" | grep -qiE 'rule violation|declined|required status check|protected branch'; then
        echo
        echo "ci-release-promote: '$REMOTE' rejected the direct push to main."
        echo "  main's branch ruleset requires a status-check context that the"
        echo "  promoted commit does not carry (a PR-only check never rides along"
        echo "  with a merge commit), or the promote actor lacks a bypass."
        echo "  Fix: require on main a check produced on push to dev/main — one"
        echo "  the promoted SHA already carries (kernel-test uses 'patch' from"
        echo "  ci-patch.yml) — or add the promote actor to the ruleset bypass."
        echo "  Details in docs/stories/KT-004-ci-release-promote-bypass.md."
    fi
    exit 1
fi

git tag "$tag" HEAD
if ! git push "$REMOTE" "$tag"; then
    echo "ci-release-promote: main pushed but tag $tag push failed — re-run after restoring remote access"
    git tag -d "$tag" >/dev/null 2>&1 || true
    exit 1
fi

echo "ci-release-promote: promoted dev → main and pushed $tag"
