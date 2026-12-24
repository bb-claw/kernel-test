---
paths:
  - "tests/programs/**"
  - "tests/ns/**"
---

C helpers injected into the initramfs. Before editing, read "C Program
Compilation Baseline" in `memory/code-quality.md` (GCC and Clang `-Werror`,
nolibc limits) and `memory/codebase-analysis.md` (use `codegraph` for these C
sources). A new program also needs build and copy steps in `lib/bootstrap.sh`
and `lib/initramfs.sh`, plus a skip guard for the absent-binary case.
