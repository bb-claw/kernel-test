#!/bin/bash
# Claude Code context wiring (KT-008): keeps the on-demand memory layout honest.
#
#   W1  CLAUDE.md @imports are repo-relative and exist (personal files belong in
#       the user-level ~/.claude/CLAUDE.md, not in a tracked file)
#   W2  launch budget: CLAUDE.md + every @import ≤ CLAUDE_CONTEXT_MAX_KB (48)
#   W3  every memory/*.md named in CLAUDE.md's "Read on demand" table exists
#   W4  every memory/*.md (except MEMORY.md, README.md) is @imported or listed
#       on demand, so no file is unreachable
#   W5  every .claude/rules/*.md has a non-empty `paths:` list (a rule without
#       one loads in every session, which defeats the point)
#   W6  every `paths:` glob matches at least one tracked file
#   W7  every memory/*.md a rule points to exists
#
# Called from make lint-context and scripts/ci-lint.sh. REPO_ROOT and
# CLAUDE_CONTEXT_MAX_KB can be overridden for testing.
set -uo pipefail

REPO_ROOT="${REPO_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
MAX_KB="${CLAUDE_CONTEXT_MAX_KB:-48}"
CLAUDE="$REPO_ROOT/CLAUDE.md"
RULES_DIR="$REPO_ROOT/.claude/rules"
rc=0

ok()   { printf '[lint-claude-context] ok:   %s\n' "$*"; }
fail() { printf '[lint-claude-context] FAIL: %s\n' "$*"; rc=1; }

[[ -f $CLAUDE ]] || { fail "CLAUDE.md not found in $REPO_ROOT"; exit 1; }

# Tracked files (or every file when REPO_ROOT is not a git checkout, e.g. tests).
if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    mapfile -t FILES < <(git -C "$REPO_ROOT" ls-files --cached --others --exclude-standard)
else
    mapfile -t FILES < <(cd "$REPO_ROOT" && find . -type f ! -path './.git/*' | sed 's#^\./##')
fi
FILE_LIST=$(printf '%s\n' "${FILES[@]}")

# glob_regex GLOB — Claude Code `paths:` glob → anchored ERE (**, *, ?).
glob_regex() {
    # shellcheck disable=SC2016  # literal regex/sed text, nothing to expand
    printf '^%s$' "$(printf '%s' "$1" | sed -e 's/[.+^$(){}|]/\\&/g' \
        -e 's#\*\*/#\x01#g' -e 's#\*\*#\x02#g' -e 's#\*#[^/]*#g' -e 's#?#[^/]#g' \
        -e 's#\x01#(.*/)?#g' -e 's#\x02#.*#g')"
}

# ── W1 + W2: imports and launch budget ───────────────────────────────────────

mapfile -t IMPORTS < <(grep -oE '^@[^[:space:]]+' "$CLAUDE" | cut -c2- || true)
bytes=$(wc -c < "$CLAUDE")
for imp in "${IMPORTS[@]}"; do
    case "$imp" in
        /*|~*) fail "CLAUDE.md imports $imp from outside the repo — load personal files from ~/.claude/CLAUDE.md"; continue ;;
    esac
    if [[ -f $REPO_ROOT/$imp ]]; then
        bytes=$(( bytes + $(wc -c < "$REPO_ROOT/$imp") ))
        ok "import $imp"
    else
        fail "CLAUDE.md imports $imp, which does not exist"
    fi
done
kb=$(( (bytes + 1023) / 1024 ))
if [[ $bytes -le $(( MAX_KB * 1024 )) ]]; then
    ok "launch context ${kb} KB / ${MAX_KB} KB (CLAUDE.md + ${#IMPORTS[@]} imports)"
else
    fail "launch context ${kb} KB exceeds ${MAX_KB} KB — move an @import to the 'Read on demand' table"
fi

# ── W3 + W4: on-demand table covers every memory file ────────────────────────

# shellcheck disable=SC2016  # the backticks are literal Markdown
mapfile -t ONDEMAND < <(sed -n '/^### Read on demand/,$p' "$CLAUDE" \
    | grep -oE '`memory/[A-Za-z0-9._-]+\.md`' | tr -d '`' | sort -u || true)
for f in "${ONDEMAND[@]}"; do
    if [[ -f $REPO_ROOT/$f ]]; then
        ok "on demand: $f"
    else
        fail "'Read on demand' lists $f, which does not exist"
    fi
done
while IFS= read -r f; do
    rel="memory/${f##*/}"
    case "${f##*/}" in MEMORY.md|README.md) continue ;; esac
    if grep -qxF "$rel" <<< "$(printf '%s\n' "${IMPORTS[@]}" "${ONDEMAND[@]}")"; then
        :
    else
        fail "$rel is neither @imported nor listed under 'Read on demand' in CLAUDE.md"
    fi
done < <(find "$REPO_ROOT/memory" -maxdepth 1 -name '*.md' 2>/dev/null | sort)

# ── W5–W7: path-scoped rules ─────────────────────────────────────────────────

shopt -s nullglob
for rule in "$RULES_DIR"/*.md; do
    name=".claude/rules/${rule##*/}"
    if [[ $(head -1 "$rule") != '---' ]]; then
        fail "$name has no YAML frontmatter — it would load in every session"
        continue
    fi
    mapfile -t globs < <(awk 'NR==1{next} /^---$/{exit} {print}' "$rule" \
        | sed -n '/^paths:/,/^[^[:space:]-]/p' | grep -E '^[[:space:]]*-' \
        | sed -E 's/^[[:space:]]*-[[:space:]]*//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/')
    if [[ ${#globs[@]} -eq 0 ]]; then
        fail "$name has no paths: list — it would load in every session"
        continue
    fi
    for g in "${globs[@]}"; do
        re=$(glob_regex "$g")
        # here-string, not a pipe: grep -q exits early and pipefail would turn
        # the producer's SIGPIPE into a false "no match"
        if grep -qE "$re" <<< "$FILE_LIST"; then
            ok "$name: $g"
        else
            fail "$name: glob '$g' matches no file"
        fi
    done
    while IFS= read -r ref; do
        [[ -f $REPO_ROOT/$ref ]] || fail "$name points to $ref, which does not exist"
    done < <(grep -oE 'memory/[A-Za-z0-9._-]+\.md' "$rule" | sort -u)
done

exit $rc
