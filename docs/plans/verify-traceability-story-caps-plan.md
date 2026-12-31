# verify-traceability checks the story capability ids

**Branch**: `fix/verify-traceability-story-caps`

## Problem

Check T1 of `scripts/verify-traceability.sh` should fail if a story names a capability in section 9 that is not in
`docs/CAPABILITIES.md`. It used the awk range `/^## 9\./,/^## /`. The title of section 9 matches both ends, so the range was one
line long, no id was ever found, and T1 always passed. The same mistake was fixed earlier in T2.

## Change

- Read section 9 up to the next `## ` title; a story without section 9 fails.
- Only ids that start with `cap.` count, so commands and paths in the text are ignored. Ids are compared literally.
- A `NEW` id of a `draft` or `ready` story is a visible skip, because the id is added in the PR that implements the story.
  From `in-progress` on it must exist.

Not changed: T2 to T4. All existing stories pass, so no document needs a correction.

## Test

`tests/ci/test-verify-traceability.sh` runs the real script on a small made-up repo: known, unknown, misspelled and new ids,
each story status, no section 9, and an id outside section 9.
