# focus-tests: cross-compiled for all 4 arches (KT-020).
# -Wno-cast-align:       ring buffer pointer arithmetic (uint32_t * from char *)
# -Wno-shorten-64-to-32: deliberate (int)syscall() on 64-bit hosts

SRC     := focus-tests.c
BIN     := focus-tests
LOG_TAG := focus

CFLAGS_CLANG_EXTRA := -Wno-cast-align -Wno-shorten-64-to-32

include ../../common.mk
