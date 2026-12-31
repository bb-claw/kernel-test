#!/bin/bash
# Rank kernel areas by the number of different patches on the subscribed lists (KT-020).
#   make lkml-scan [DAYS=14]
#
# LKML_MAILDIRS: maildir folders (globs allowed), set in local.mk. Reads only the headers of
# recent mails, writes nothing there. Prints areas and titles, no names and no addresses.
# It counts; which areas get a test is decided by a person. Exit 2: no mail found.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
AREAS="$REPO_ROOT/tests/focus-areas.txt"
DAYS=${DAYS:-14}
TOP=${TOP:-15}

no_mail() { warn "$*"; exit 2; }
[[ $DAYS =~ ^[1-9][0-9]*$ ]] || die "DAYS must be a number, got: $DAYS"
[[ -n ${LKML_MAILDIRS:-} ]] || no_mail "LKML_MAILDIRS is not set — in local.mk: LKML_MAILDIRS := \$(HOME)/mail/INBOX/*_LKML_*"

dirs=()
for d in $LKML_MAILDIRS; do   # unquoted on purpose: globs
    for sub in cur new; do [[ -d $d/$sub ]] && dirs+=("$d/$sub"); done
done
[[ ${#dirs[@]} -gt 0 ]] || no_mail "no maildir folder matches LKML_MAILDIRS=$LKML_MAILDIRS"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
since=$(date -d "$DAYS days ago" +%Y%m%d)

# One line per mail: date<TAB>subject. Mails arrive after they are sent, so mtime preselects.
find "${dirs[@]}" -type f -mtime "-$((DAYS + 2))" -print0 | xargs -0 -r awk '
    function flush_mail() { if (date != "" && subject != "") print date "\t" subject; date = subject = field = "" }
    BEGIN { split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", m, " "); for (i in m) mon[m[i]] = i }
    FNR == 1 { flush_mail() }
    { sub(/\r$/, "") }
    /^$/ { nextfile }
    /^[ \t]/ { if (field == "s") { sub(/^[ \t]+/, " "); subject = subject $0 } next }
    { field = "" }
    tolower($1) == "subject:" { field = "s"; sub(/^[^:]*:[ \t]*/, ""); subject = $0; gsub(/\t/, " ", subject) }
    tolower($1) == "date:" { for (i = 2; i <= 5; i++) if ($i in mon) date = sprintf("%04d%02d%02d", $(i+1), mon[$i], $(i-1)) }
    END { flush_mail() }
' | awk -F'\t' -v s="$since" '$1 >= s' > "$tmp/mails"
[[ -s $tmp/mails ]] || no_mail "no mail of the last $DAYS days in: $LKML_MAILDIRS"

newest=$(cut -f1 "$tmp/mails" | sort | tail -1)
[[ $newest -ge $(date -d '2 days ago' +%Y%m%d) ]] || warn "the newest mail is from $newest: is the mail sync running?"

# Different patch titles: the same patch is sent in several versions and to several series
cut -f2 "$tmp/mails" | grep -E '^\[[^]]*PATCH' | grep -vE '^\[[^]]* 0+/[0-9]+\]' \
    | sed -E 's/^(\[[^]]*\] *)+//' | sort -u > "$tmp/titles" || true

printf 'Kernel lists, last %d days: %d mails, %d different patches\n\n' \
    "$DAYS" "$(wc -l < "$tmp/mails")" "$(wc -l < "$tmp/titles")"
printf '%-8s %-32s %s\n' Patches Area 'Our test'
awk -F' *; *' '
    NR == FNR { if ($0 !~ /^#/ && NF >= 3) { n = split($1, p, "|"); for (i = 1; i <= n; i++) { area[p[i]] = $2; test[$2] = $3 } } next }
    { t = tolower($0); if (t !~ /^[a-z0-9_.-]+[^:]*:/) next
      match(t, /^[a-z0-9_.-]+/); k = substr(t, 1, RLENGTH)
      a = (k in area) ? area[k] : k; if (!(a in test)) test[a] = "no test"; count[a]++ }
    END { for (a in count) printf "%d\t%s\t%s\n", count[a], a, test[a] }
' "$AREAS" "$tmp/titles" | sort -k1,1nr -k2 | awk -F'\t' -v top="$TOP" '
    $3 == "-" { other = other (other ? ", " : "") $2 " " $1; next }
    ++n <= top { printf "%-8s %-32s %s\n", $1, $2, $3 }
    END { if (other) print "\nNot possible in a small VM: " other }'

printf '\nBug reports without a patch (newest first, at most 10):\n'
sort -r "$tmp/mails" | awk -F'\t' '
    $2 ~ /^ *([Rr][Ee]|[Aa][Ww]|[Ff][Ww][Dd]?):/ || $2 ~ /^\[[^]]*PATCH/ || $2 ~ /^\[?GIT PULL/ || $2 ~ /^FAILED:/ { next }
    tolower($2) ~ /regression|\[bug\]|bug:|kasan|use-after-free|uaf |oops|panic|deadlock/ && !seen[$2]++ {
        if (++n <= 10) printf "  %s  %s\n", $1, substr($2, 1, 110) }'

# Patches for the devices in tests/hw/*.txt; new IDs and quirks for other models are left out (KT-021)
printf '\nYour hardware (tests/hw/):\n'
for f in "${HW_DIR:-$REPO_ROOT/tests/hw}"/{laptop,vf2}.txt; do
    [[ -f $f ]] || continue
    awk -F' *; *' -v machine="$(basename "$f" .txt)" '
        NR == FNR { if ($0 !~ /^#/ && NF >= 4) { n++; check[n] = $1; dev[n] = $2; re[n] = $4 } next }
        { t = tolower($0); if (t ~ /quirk|fixup for|device id|new id/) next
          for (i = 1; i <= n; i++) if (t ~ re[i]) { c[i]++; if (c[i] <= 3) title[i] = title[i] "\n             " substr($0, 1, 100) } }
        END { for (i = 1; i <= n; i++) if (c[i]) {
                  any = 1
                  printf "  %-8s %3d  %s (%s)%s\n", machine, c[i], dev[i], (check[i] == "-" ? "no check" : "check: " check[i]), title[i]
                  if (c[i] > 3) printf "             ... and %d more\n", c[i] - 3 }
              if (!any) printf "  %-8s   no patches\n", machine }' "$f" "$tmp/titles"
done
