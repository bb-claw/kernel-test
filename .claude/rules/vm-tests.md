---
paths:
  - "tests/custom/**"
  - "tests/001_smoke.sh"
  - "lib/initramfs.sh"
---

VM tests run under Toybox sh, not bash. Before editing, read the Toybox
sections of `memory/code-quality.md` (it hides exit codes in `$(…)`, runs both
branches of `elif`, and lacks `awk`/`tr`), and `memory/test-inventory.md`.
Adding, renaming or removing a test: update `memory/test-inventory.md` in the
same commit; the hooks reject an unlisted test.
