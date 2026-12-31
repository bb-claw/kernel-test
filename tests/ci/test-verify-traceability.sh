#!/bin/bash
# verify-traceability finds capability ids in a story's section 9 that CAPABILITIES.md does not have.
set -euo pipefail
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
# shellcheck source=tests/ci/lib.sh
. "$REPO/tests/ci/lib.sh"
tmpdir; T="$_LAST_TMPDIR"
mkdir -p "$T/scripts" "$T/docs/stories" "$T/tests/ci"
cp "$REPO/scripts/verify-traceability.sh" "$T/scripts/"
: > "$T/tests/ci/test-a.sh"
# shellcheck disable=SC2016  # backticks are Markdown
printf '# Capabilities\n\n## Registry\n\n### cap.a.known\n\nText.\n\n- **Covered by:** `tests/ci/test-a.sh`\n' > "$T/docs/CAPABILITIES.md"
printf '| Id | Status | Slug |\n|---|---|---|\n| KT-901 | shipped | x |\n' > "$T/docs/stories/INDEX.md"

check() {   # check STATUS SECTION_9_TEXT — sets rc and OUT
    printf -- '---\nstatus: %s   # draft → shipped\n---\n\n## 8. Before\n\n`cap.x.before`\n\n## 9. Capabilities\n\n%s\n\n## References\n\n`cap.x.after`\n' \
        "$1" "$2" > "$T/docs/stories/KT-901-x.md"
    run
}
run() { rc=0; OUT=$("$T/scripts/verify-traceability.sh" 2>&1) || rc=$?; }

# shellcheck disable=SC2016  # backticks are Markdown
{
begin_test "ids that exist"
check shipped '- NEW `cap.a.known` — text, see `make lint`'
assert_eq "$rc" 0 "known id passes; ids outside section 9 and commands are ignored"
assert_contains "$OUT" "KT-901-x.md: CAP cap.a.known in" "the id was really checked"

begin_test "ids that do not exist"
check shipped '- NEW `cap.a.missing` — text'
assert_eq "$rc" 1 "unknown id fails"
assert_contains "$OUT" "CAP cap.a.missing missing" "and is named"
check in-progress '- NEW `cap.a.missing` — text'; assert_eq "$rc" 1 "also in progress"
check shipped '- EXT `cap.aXknown` — text';       assert_eq "$rc" 1 "a dot is not a wildcard"
check shipped $'- NEW `cap.a.known` — text\n- NEW `cap.a.missing` — text'
assert_eq "$rc" 1 "the second id is checked too"

check shipped '- NEW cap.a.missing. Text';        assert_eq "$rc" 1 "an id without backticks is checked"
check shipped '- NEW cap.a.known. Text';          assert_eq "$rc" 0 "and found"

begin_test "stories that are not built yet"
for s in draft ready; do
    check $s '- NEW `cap.a.missing` — text'; assert_eq "$rc" 0 "$s: new id is allowed"
    assert_contains "$OUT" "skip KT-901-x.md: CAP cap.a.missing" "$s: and shown as skip"
    check $s '- EXT `cap.a.missing` — text'; assert_eq "$rc" 1 "$s: an id to extend must exist"
done

begin_test "stories without ids"
check shipped 'No new capability id.'
assert_eq "$rc" 0 "no id is allowed"
assert_contains "$OUT" "names no CAP" "and shown"
printf -- '---\nstatus: shipped\n---\n\n## 8. Before\n' > "$T/docs/stories/KT-901-x.md"; run
assert_eq "$rc" 1 "no section 9 fails"
}

finish
