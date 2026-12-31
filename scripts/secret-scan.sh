#!/bin/sh
# secret-scan.sh — the fleet secret gate (SH-075). The only place that calls the scanner.
#
# Owned by bboortz/shepherd and copied unchanged into every managed repo; the fleet audit
# and `shepherd-bump --verify-secret-scan` compare the copies.
#
# Usage:
#   secret-scan.sh staged            staged content (commit hook)
#   secret-scan.sh push              the commits being pushed (pre-push hook; reads PRE_COMMIT_*)
#   secret-scan.sh range BASE HEAD   commits in HEAD that are not in BASE (PR check, decides)
#   secret-scan.sh full              all history
#   secret-scan.sh self-test         commit a fake secret in a throwaway repo; `push` must block it
#
# Exit codes: 0 clean, 1 secret found (self-test: not blocked), 2 could not scan
#
# `range` takes .gitleaks.toml and .gitleaksignore from BASE and ignores `gitleaks:allow`
# comments, so a PR cannot excuse its own secret. The other modes use the checkout's files.
# A .gitleaks.toml must keep the built-in rules ([extend] useDefault = true).
#
# Not scanned: file names, tag messages, commit headers such as the author, text after a NUL
# in a commit message, the inside of archives, and other encodings than UTF-8/16.

set -eu

say() { printf 'secret-scan: %s\n' "$*" >&2; }
die() { say "$*"; exit 2; }
usage() { sed -n '7,12s/^# \{0,1\}//p' "$0" >&2; exit 2; }

mode=${1:-}
case "$mode:$#" in
  staged:1|push:1|full:1|self-test:1) ;;
  range:3) case "$2$3" in -*) usage ;; esac; case $3 in -*) usage ;; esac ;;
  *) usage ;;
esac

command -v git >/dev/null 2>&1 || die "git not installed"
command -v gitleaks >/dev/null 2>&1 \
  || die "gitleaks not installed — https://github.com/gitleaks/gitleaks#installing"
# Both would replace the config chosen below.
unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
export GIT_NO_REPLACE_OBJECTS=1

# The user's git config must not change the diff that the scanner parses: with
# color.ui=always gitleaks finds nothing and reports success. GIT_CONFIG_PARAMETERS carries
# the settings of `git -c … push` and would win over the ones set here.
plain_git() {
  unset GIT_CONFIG_PARAMETERS
  GIT_CONFIG_COUNT=${GIT_CONFIG_COUNT:-0}
  for kv in color.ui=false color.diff=false log.showRoot=true; do
    export "GIT_CONFIG_KEY_$GIT_CONFIG_COUNT=${kv%%=*}" "GIT_CONFIG_VALUE_$GIT_CONFIG_COUNT=${kv#*=}"
    GIT_CONFIG_COUNT=$((GIT_CONFIG_COUNT + 1))
  done
  export GIT_CONFIG_COUNT
}
plain_git

# Forget the repo that a git hook points to (GIT_DIR, GIT_INDEX_FILE, …).
other_repo() {
  # shellcheck disable=SC2046  # one name per word is wanted
  unset $(git rev-parse --local-env-vars)
  plain_git
}

self=$(cd "$(dirname "$0")" && pwd)/${0##*/}
if [ "$mode" = self-test ]; then
  # Tests the copy it was called as, whether or not that directory is a repo.
  top=$(dirname "$(dirname "$self")")
else
  top=$(git rev-parse --show-toplevel 2>/dev/null) || die "not in a git checkout"
  common=$(cd "$(git rev-parse --git-common-dir)" && pwd) || die "cannot find the git directory"
fi
cd "$top"

tmp=$(mktemp -d) || die "cannot create a temporary directory"
trap 'rm -rf "$tmp"' EXIT

# %q: file names come from the commit, and CI logs act on lines that start with "::".
cat > "$tmp/report.tmpl" <<'TMPL'
{{ range . }}  {{ .RuleID }}, {{ printf "%q" .File }}:{{ .StartLine }}{{ if .Commit }}, commit {{ printf "%.12s" .Commit }}{{ end }}
{{ end -}}
TMPL

# scan WHAT SOURCE CONFIG FLAG LOG_ARG… — two passes, print the findings, exit.
#
# Pass 1 scans the commits. gitleaks' built-in rules skip files by name (*.svg, *.pdf,
# lock files, vendor/, node_modules/ and more), so a file name could hide a secret. Pass 2
# therefore copies every block of added lines, and every commit message, into its own
# neutrally named file in a throwaway repo and scans that. Findings of generic-api-key, the
# rule that guesses, do not count there. `gitleaks stdin` would be simpler, but it drops
# input that looks binary and loses secrets where it cuts its buffer.
#
# gitleaks exits 1 on its own errors, so findings get their own code. It exits 0 when git
# fails half way and only logs the error, so any logged error counts as "could not scan".
scan() {
  what=$1; src=$2; config=$3; flag=$4; shift 4

  if [ "$mode" = staged ]; then set -- --staged; else set -- --log-opts="$LOG_OPTS $*"; fi
  leaks "$tmp/report.tmpl" "$tmp/found1" git "$src" --config "$config" $flag "$@"

  # The project's own exceptions still apply, except those by path or commit.
  two=$tmp/pass2.git
  (other_repo; git init -q --bare "$two") || die "cannot create a temporary repo"
  { diff_text || : > "$tmp/failed"; } | tr '\000' '\001' | { added_lines || : > "$tmp/failed"; } \
    | (other_repo; git --git-dir="$two" fast-import --quiet --done) || die "could not store the diff of $what"
  [ ! -e "$tmp/failed" ] || die "could not read the diff of $what"
  (other_repo; leaks "$tmp/lines.tmpl" "$tmp/found2" git "$two" --config "$config" $flag --log-opts="$LOG_OPTS refs/heads/scan") || exit 2

  # Turn the file names back into commit, file and line; drop what .gitleaksignore lists
  # (FILE:RULE:LINE, optionally with COMMIT: in front).
  if [ -f .gitleaksignore ]; then cp .gitleaksignore "$tmp/ignore"; else : > "$tmp/ignore"; fi
  LC_ALL=C awk -F '\t' '
    FILENAME == ARGV[1] { ignore[$0] = 1; next }
    FILENAME == ARGV[2] { split($0, f, " "); if (f[3] != "generic-api-key") { hits++; hit[hits] = $0; want[f[1]] = 1 }; next }
    $1 in want { sha[$1] = $2; line[$1] = $3; file[$1] = $4 }
    END {
      for (i = 1; i <= hits; i++) {
        split(hit[i], f, " "); k = f[1]
        if (!(k in file)) exit 1
        at = line[k] + f[2] - 1; where = file[k] ":" f[3] ":" at
        if ((where in ignore) || ((sha[k] ":" where) in ignore)) continue
        printf "  %s, \"%s\":%d%s\n", f[3], file[k], at, sha[k] == "" ? "" : ", commit " substr(sha[k], 1, 12)
      }
    }' "$tmp/ignore" "$tmp/found2" "$tmp/map" > "$tmp/found2.txt" || die "could not read the findings"

  cat "$tmp/found1" "$tmp/found2.txt" | LC_ALL=C sort -u > "$tmp/found"
  if [ -s "$tmp/found" ]; then
    say "$(wc -l < "$tmp/found" | tr -d ' ') finding(s) in $what:"
    cat "$tmp/found" >&2
    say "a secret that was pushed must be rotated; removing it is not enough"
    exit 1
  fi
  say "clean: $what"
  exit 0
}

# leaks TEMPLATE REPORT ARG… — one gitleaks run; the findings land in REPORT.
leaks() {
  tmpl=$1; report=$2; shift 2
  rc=0; : > "$report"
  gitleaks "$@" --redact --no-banner --no-color --log-level info --exit-code 42 \
    --report-format template --report-template "$tmpl" --report-path "$report" > "$tmp/log" 2>&1 || rc=$?
  if { [ "$rc" != 0 ] && [ "$rc" != 42 ]; } || grep -qE ' (ERR|FTL|PNC) ' "$tmp/log" \
    || { [ "$rc" = 42 ] && [ ! -s "$report" ]; }; then
    cat "$tmp/log" >&2
    die "could not scan $what (gitleaks exit $rc)"
  fi
}

# has_rules CONFIG — does this config still find secrets? One without `useDefault = true`
# leaves gitleaks without rules, and then everything is clean. The test plants fake secrets
# of three kinds in two forms; one kind may be missing, because a project can disable or
# allow it. This catches rules lost by accident; a config written around it needs a reviewer.
has_rules() {
  what="the test of $1"
  if [ ! -d "$tmp/fake.git" ]; then
    letters() { LC_ALL=C tr -dc "$1" < /dev/urandom 2>/dev/null | head -c "$2"; }
    (other_repo; git init -q --bare "$tmp/fake.git") || die "cannot create a temporary repo"
    # A random file name, so that no .gitleaksignore can list the fakes.
    { printf 'commit refs/heads/scan\ncommitter scan <scan@example.invalid> 0 +0000\ndata 0\n\n'
      printf 'M 100644 inline %s\ndata <<END\n' "$(letters a-z 24)"
      for form in 'a = ' 'a: '; do
        printf '%sghp_%s\n' "$form" "$(letters A-Za-z0-9 36)"
        printf '%sAKIA%s\n' "$form" "$(letters A-Z2-7 16)"
        printf '%sglpat-%s\n' "$form" "$(letters A-Za-z0-9 20)"
      done
      echo END
    } | (other_repo; git --git-dir="$tmp/fake.git" fast-import --quiet) || die "cannot store the fake secrets"
  fi
  (other_repo; leaks "$tmp/lines.tmpl" "$tmp/fakes" git "$tmp/fake.git" --config "$1" --log-opts="$LOG_OPTS refs/heads/scan") || return 1
  [ "$(awk '$3 != "generic-api-key" { print $2 }' "$tmp/fakes" | sort -u | wc -l)" -ge 4 ]
}
no_rules() { die "$1 misses most of the fake secrets planted to test it, so a scan would prove little; it needs [extend] with useDefault = true, and no exception that allows everything"; }

# diff_text — the same changes that pass 1 looks at.
diff_text() {
  # shellcheck disable=SC2086  # options and commits, one per word
  if [ "$mode" = staged ]; then git diff --cached -U0 $DIFF_OPTS
  else git -C "$src" log -p -U0 $LOG_OPTS $range; fi
}

# added_lines — turn the diff into a `git fast-import` stream with one file per block of
# added lines and per line of a commit message. $tmp/map gets, for every such file,
# TAB-separated: its name, commit, first line in the original, original file. The hunk
# header says how many lines follow, so content cannot pose as a header. Fails on any line
# it does not know.
#
# NUL arrives as \001. A line that has one is written twice: without it, which makes
# UTF-16 readable, and with a space in its place, because NUL separates strings in binaries.
# A few rules look at the extension; none of the extensions kept is one gitleaks skips.
added_lines() {
  : > "$tmp/map"
  end=$(od -An -N16 -tx1 < /dev/urandom | tr -d ' \n')
  [ "${#end}" = 32 ] || return 1
  LC_ALL=C awk -v map="$tmp/map" -v end="$end" '
    function put(l,   x) {
      if (index(l, "\001")) { x = l; gsub("\001", "", x); gsub("\001", " ", l); l = x " " l }
      print l
    }
    function open_block(line, name,   path) {
      n++; path = int(n / 1000) "/" n
      if (match(name, /\.(ya?ml|tf|hcl|php)$/)) path = path substr(name, RSTART)
      printf "%s\t%s\t%d\t%s\n", path, sha, line, name > map
      print "M 100644 inline " path; print "data <<" end
    }
    function close_block() { print end; print "" }
    BEGIN {
      print "feature done"; print "commit refs/heads/scan"
      print "committer scan <scan@example.invalid> 0 +0000"; print "data 0"; print ""
    }
    old > 0 || new > 0 {
      c = substr($0, 1, 1)
      if (c == "+") { put(substr($0, 2)); if (--new == 0) close_block() }
      else if (c == "-") old--
      else if (c != "\\") { bad = 1; exit }
      next
    }
    /^commit [0-9a-f]+( \(from [0-9a-f]+\))?$/ { sha = $2; msg = 0; next }
    /^    / { open_block(++msg, "(commit message)"); put(substr($0, 5)); close_block(); next }
    /^\+\+\+ / { file = substr($0, 5); sub(/\t$/, "", file); sub(/"$/, "", file); sub(/^"?b\//, "", file); next }
    /^@@ -/ {
      split(substr($2, 2), o, ","); split(substr($3, 2), w, ",")
      old = ($2 ~ /,/) ? o[2] : 1; new = ($3 ~ /,/) ? w[2] : 1
      if (new > 0) open_block(w[1], file)
      next
    }
    /^(diff --git |index |--- |old mode |new mode |new file mode |deleted file mode |similarity index )/ { next }
    /^(dissimilarity index |rename |copy |Merge: |Author: |Date: |\\ No newline)/ || $0 == "" { next }
    { bad = 1; exit }   # not a form git writes with these options, so nothing here is certain
    END { if (bad || old > 0 || new > 0) exit 1; print "done" }'
}

DIFF_OPTS="--text --no-color --inter-hunk-context=0 --no-ext-diff --no-textconv --submodule=short --src-prefix=a/ --dst-prefix=b/"
LOG_OPTS="$DIFF_OPTS --diff-merges=first-parent --pretty=medium --no-show-signature --no-notes \
--no-decorate --encoding=none"

commit() { git rev-parse --quiet --verify --end-of-options "$1^{commit}" 2>/dev/null || die "cannot resolve commit '$1'"; }
short() { printf '%.12s' "$1"; }
need_full_clone() {
  [ "$(git rev-parse --is-shallow-repository)" = false ] || die "shallow clone, history is missing (CI: fetch-depth: 0)"
}

printf '{{ range . }}{{ .File }} {{ .StartLine }} {{ .RuleID }}\n{{ end }}' > "$tmp/lines.tmpl"
printf '[extend]\nuseDefault = true\n' > "$tmp/default.toml"
config=$tmp/default.toml
if [ -f .gitleaks.toml ]; then
  config=$top/.gitleaks.toml
  case $mode in staged|push|full) has_rules "$config" || no_rules .gitleaks.toml ;; esac
fi

case $mode in
  staged)
    # The empty tree as attribute source has the effect of --text for attributes.
    GIT_ATTR_SOURCE=$(git hash-object -t tree /dev/null); export GIT_ATTR_SOURCE
    scan "staged content" . "$config" "" ;;

  full)
    need_full_clone
    range=--all
    scan "full history" . "$config" "" $range ;;

  push)
    from=${PRE_COMMIT_FROM_REF:-}; to=${PRE_COMMIT_TO_REF:-}
    if [ -n "$from" ] && [ -n "$to" ]; then
      from=$(commit "$from"); to=$(commit "$to")
      range=$from..$to
      scan "$(short "$from")..$(short "$to")" . "$config" "" "$range"
    fi
    [ -z "$from$to" ] || die "only one of PRE_COMMIT_FROM_REF and PRE_COMMIT_TO_REF is set"
    # pre-commit names only the branch when the root commit is new to the remote.
    to=$(commit "${PRE_COMMIT_LOCAL_BRANCH:-HEAD}")
    need_full_clone
    range=$to
    scan "all commits up to $(short "$to")" . "$config" "" "$range" ;;

  range)
    base=$(commit "$2"); head=$(commit "$3")
    need_full_clone
    # gitleaks reads .gitleaksignore from its working directory and from the source, so it
    # runs in an empty directory on the git directory, never in the checkout.
    mkdir "$tmp/rules"
    cp "$tmp/default.toml" "$tmp/rules/.gitleaks.toml"
    for f in .gitleaks.toml .gitleaksignore; do
      if [ -n "$(git ls-tree "$base" -- "$f")" ]; then
        git show "$base:$f" > "$tmp/rules/$f" || die "cannot read $f from the base commit"
      fi
    done
    [ -z "$(git ls-tree "$head" -- .gitleaks.toml)" ] \
      || git show "$head:.gitleaks.toml" > "$tmp/head.toml" || die "cannot read .gitleaks.toml from the PR"
    other_repo
    cd "$tmp/rules"
    # A PR may not bring or keep a config without rules. If one is on the base branch, the
    # built-in rules take its place; otherwise the PR that repairs it could not pass either.
    [ ! -f "$tmp/head.toml" ] || has_rules "$tmp/head.toml" || no_rules "the PR's .gitleaks.toml"
    if [ -n "$(git -C "$common" ls-tree "$base" -- .gitleaks.toml)" ] && ! has_rules "$tmp/rules/.gitleaks.toml"; then
      say "the base branch's .gitleaks.toml misses the fake secrets, using the built-in rules"
      cp "$tmp/default.toml" "$tmp/rules/.gitleaks.toml"
    fi
    range=$base..$head
    scan "$(short "$base")..$(short "$head")" "$common" "$tmp/rules/.gitleaks.toml" --ignore-gitleaks-allow "$range" ;;

  self-test)
    # shellcheck disable=SC2046
    unset $(git rev-parse --local-env-vars) PRE_COMMIT_LOCAL_BRANCH SKIP
    # The user's git config stays in force, because the hook runs with it as well.
    fake_commit() { git -c commit.gpgSign=false -c core.hooksPath=/dev/null commit -q --allow-empty -m "$1"; }
    export GIT_AUTHOR_NAME=self-test GIT_AUTHOR_EMAIL=self-test@example.invalid
    export GIT_COMMITTER_NAME=self-test GIT_COMMITTER_EMAIL=self-test@example.invalid
    git init -q "$tmp/repo"
    for f in .gitleaks.toml .gitleaksignore; do [ ! -f "$f" ] || cp "$f" "$tmp/repo/"; done
    config=
    if [ -f .pre-commit-config.yaml ]; then
      config=$top/.pre-commit-config.yaml
      mkdir "$tmp/repo/scripts"; cp "$config" "$tmp/repo/"; cp -p "$self" "$tmp/repo/scripts/secret-scan.sh"
    fi
    cd "$tmp/repo"
    git add -A; fake_commit base; from=$(git rev-parse HEAD)
    # A generated token in the form of a GitHub PAT; never stored anywhere else.
    printf 'token = ghp_%s\n' "$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom 2>/dev/null | head -c 36)" > config.env
    git add -A; fake_commit secret
    rc=0
    PRE_COMMIT_FROM_REF=$from PRE_COMMIT_TO_REF=$(git rev-parse HEAD) "$self" push > "$tmp/out" 2>&1 || rc=$?
    case $rc in
      1) ;;
      0) say "self-test: fake secret NOT blocked — does .gitleaks.toml allow everything?"; exit 1 ;;
      *) cat "$tmp/out" >&2; die "self-test: not proven (exit $rc)" ;;
    esac
    # Then through pre-commit with the repo's own hook config, as on a real push.
    if [ -n "$config" ] && command -v pre-commit >/dev/null 2>&1; then
      rc=0
      pre-commit run secret-scan-push --hook-stage pre-push --from-ref "$from" --to-ref "$(git rev-parse HEAD)" \
        > "$tmp/out" 2>&1 || rc=$?
      if [ "$rc" = 0 ]; then say "self-test: fake secret NOT blocked by the pre-commit hook"; exit 1; fi
      grep -q 'secret-scan: .* finding(s) in ' "$tmp/out" || { cat "$tmp/out" >&2; die "self-test: not proven, the pre-commit hook failed"; }
      say "self-test: fake secret blocked, also through pre-commit"
    else
      say "self-test: fake secret blocked (hook not run: needs pre-commit and .pre-commit-config.yaml)"
    fi
    exit 0 ;;
esac
