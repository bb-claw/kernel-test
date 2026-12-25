---
paths:
  - "tests/custom/**"
  - "tests/001_smoke.sh"
  - "lib/initramfs.sh"
---

VM tests run under BusyBox sh, not bash. Before editing, read the "VM Test
Scripts" section of `memory/code-quality.md` (`/proc/self` redirects, builtins
that do not fork, `sleep` on i386), and `memory/test-inventory.md`.
Adding, renaming or removing a test: update `memory/test-inventory.md` in the
same commit; the hooks reject an unlisted test.
