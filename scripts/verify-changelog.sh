#!/bin/sh
# verify-changelog.sh — SH-063 canonical fleet verify-changelog target.
#
# Asserts the current version is DOCUMENTED in CHANGELOG.md: either a stamped
# heading `## [v<VERSION>]` (or `## [<VERSION>]`), OR a non-empty
# `## [Unreleased]` section (at least one non-blank, non-heading line under
# it). This is a superset of the strict "stamped heading only" rule (see
# healthy's scripts/verify-changelog.sh) — it also accepts work-in-progress
# notes parked under Unreleased, which is shepherd's own convention.
#
# Version source: ./VERSION (trimmed) if present, else `.version` from
# ./package.json. Neither present => FAIL.
#
# Idempotent / side-effect-free. Bypass with SKIP_CHANGELOG=1 (emergencies
# only — document in the PR).
set -eu

if [ "${SKIP_CHANGELOG:-}" = "1" ]; then
  echo "verify-changelog: skipped (SKIP_CHANGELOG=1)"
  exit 0
fi

version=""
if [ -f ./VERSION ]; then
  version=$(tr -d '[:space:]' < ./VERSION)
elif [ -f ./package.json ]; then
  version=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' package.json | head -1)
fi

if [ -z "$version" ]; then
  echo "FAIL: no version source (./VERSION or ./package.json with .version) at repo root" >&2
  exit 1
fi

if [ ! -f ./CHANGELOG.md ]; then
  echo "FAIL: CHANGELOG.md missing at repo root" >&2
  exit 1
fi

# Stamped heading: "## [v<version>]" or "## [<version>]".
if grep -Fq "## [v${version}]" CHANGELOG.md || grep -Fq "## [${version}]" CHANGELOG.md; then
  echo "verify-changelog: ok (stamped heading for $version)"
  exit 0
fi

# Non-empty Unreleased section: at least one non-blank line that is itself
# not a #/##/### heading, between "## [Unreleased]" and the next "## " (or
# EOF).
unreleased_body=$(awk '
  /^## \[Unreleased\]/ { in_block = 1; next }
  in_block && /^## / { exit }
  in_block { print }
' CHANGELOG.md)

has_content=$(printf '%s\n' "$unreleased_body" | awk '
  /^[[:space:]]*$/ { next }
  /^#{1,3}[[:space:]]/ { next }
  { found = 1 }
  END { print found + 0 }
')

if [ "$has_content" = "1" ]; then
  echo "verify-changelog: ok ($version documented under [Unreleased])"
  exit 0
fi

echo "FAIL: CHANGELOG.md has no entry for VERSION $version" >&2
echo "      expected either a heading: ## [v${version}] (or ## [${version}])" >&2
echo "      or at least one non-blank line under an ## [Unreleased] section" >&2
echo "      add an entry, then re-stage. bypass: SKIP_CHANGELOG=1" >&2
exit 1
