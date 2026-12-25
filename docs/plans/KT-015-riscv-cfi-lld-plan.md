# KT-015 — riscv-cfi-lld: plan

**Story**: [`docs/stories/KT-015-riscv-cfi-lld.md`](../stories/KT-015-riscv-cfi-lld.md)
**Branch**: `fix/KT-015-riscv-cfi-lld`
**Status**: shipped

## Situation

`arch/riscv/kernel/vdso/Makefile` links the vDSO with `$(LD) $(CFI_FULL) …`, and `CFI_FULL`
is `-fcf-protection=full`, a compiler flag. LLD stops with `unknown argument`. BFD reads it
as `-f cf-protection=full` and adds a bogus `AUXILIARY` entry. The flag is only set with
`RISCV_USER_CFI`, which needs a compiler that knows Zicfilp and Zicfiss.

## Evidence

`kunitnsconfig` riscv, 7.3.11-rc1, GCC 16.2.1, binutils 2.47, LLD 23.1.7, 2026-12-25:

| Linker | `RISCV_USER_CFI` | Result |
|---|---|---|
| LLD | on | build fails |
| BFD | on | hangs after `Run /init` |
| BFD | off | hangs after `Run /init` |
| LLD | off | ✅ 52/52 |

## Design decisions

- **Switch the option off, do not switch the linker.** BFD kernels do not boot here.
- **Check the kernel source for the faulty line.** The workaround ends by itself.
- **After the overlays, before `olddefconfig`**, so it covers every profile. `make replay`
  skips this step on purpose: it must reproduce the archived config.
- **Decide the linker once.** `LINKER` is now `lld` only if LLD is really used.
- **The report reads the builds it lists**, and shows `bfd, lld` when they differ.

## Scope

- `lib/build.sh`, `lib/report.sh`
- `tests/ci/test-KT-015-riscv-cfi-lld.sh`; `tests/ci/test-lld.sh` loses five blocks that
  tested a copy of the old code. The new test runs the real scripts instead.

## Non-goals

- A kernel patch, and the cause of the BFD hang.

## Breaking changes

- [x] None. `RISCV_USER_CFI` is not tested on riscv with LLD, where it did not build before.

## Rollout

- [x] `README.md`: no change needed (no target or variable changed)
- [x] `memory/project.md`, `docs/CAPABILITIES.md` updated
- [x] `docs/stories/INDEX.md` row updated to `shipped` (PR #190 merged as d2c329e)

## Testing commands

```sh
bash tests/ci/test-KT-015-riscv-cfi-lld.sh
make all NO_FETCH=1 CONFIGS=kunitnsconfig ARCHS=riscv
```

## Shipping evidence (fill at pre-ship audit)

### Lens 1 — Gherkin coverage

| Scenario (from story §8) | Test pointer | Status |
|---|---|---|
| a kernel with the bug builds | `tests/ci/test-KT-015-riscv-cfi-lld.sh` "affected kernel" | ✅ |
| a fixed kernel is tested completely | `tests/ci/test-KT-015-riscv-cfi-lld.sh` "fixed kernel" | ✅ |
| the report names the right linker | `tests/ci/test-KT-015-riscv-cfi-lld.sh` "the report names the linker" | ✅ |

### Lens 2 — Capability coverage

| CAP id (from story §9) | Test pointer | Status |
|---|---|---|
| `cap.build.linker` | `tests/ci/test-KT-015-riscv-cfi-lld.sh` + `docs/CAPABILITIES.md#cap.build.linker` | ✅ |

### Lens 3 — Real run

Laptop with GCC 16.2.1 and LLD 23.1.7, kernel 7.3.11-rc1, 2026-12-25:

- `make all CONFIGS="kunitnsconfig tinyconfig" ARCHS=riscv`: `kunitnsconfig` 52/52 and KUnit
  29/29 (did not build before), `tinyconfig` 52/52.
- `make all CONFIGS=tinyconfig`: 4 of 4 kernels 52/52, report says `Linker: lld`.
- The new test on the old code: 6 of 20 checks fail.
