---
paths:
  - "lib/**/*.sh"
  - "scripts/**/*.sh"
  - "tests/ci/**/*.sh"
  - ".githooks/*"
  - "Makefile"
---

Host-side bash (`set -euo pipefail`, bash 5.1 in CI). Before editing, read the
"Bash Lib Script Pitfalls" section of `memory/code-quality.md`: empty-array
subscripts, `declare -A` without `=()`, and `grep` in `$(…)` under `pipefail`
abort the script. Every new script or binary needs a `tests/ci/test-*.sh`.
