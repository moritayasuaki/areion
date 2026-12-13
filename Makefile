ARCH ?= $(shell uname -m | sed 's/^aarch64$$/arm64/')
CFLAGS ?= -O3
ASFLAGS ?=
ifeq ($(ARCH),riscv64)
ASFLAGS += -march=rv64gcv_zvkned
endif
WARN := -Wall -Wextra -Werror -pedantic
OBJ := build/$(ARCH)/areion.o
LIB := build/$(ARCH)/libareion.a
WAT2WASM ?= wat2wasm
RISP ?= risp
CPUS := arm64 x86_64 riscv64

.PHONY: all test bench bench-wasm test-risp proofs regen check-asm gpu test-gpu test-wasm verify
all: $(LIB)

build build/$(ARCH):
	mkdir -p $@

$(OBJ): asm/$(ARCH).S | build/$(ARCH)
	$(CC) $(CPPFLAGS) $(ASFLAGS) -c $< -o $@

$(LIB): $(OBJ)
	$(AR) rcs $@ $<

build/$(ARCH)/test: tests/test.c include/areion.h $(LIB)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude $< $(LIB) $(LDFLAGS) -o $@

test: build/$(ARCH)/test
	$(RUNNER) ./$<

build/$(ARCH)/probe: bench/probe.c include/areion.h $(LIB)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude $< $(LIB) $(LDFLAGS) -o $@

test-risp:
	$(RISP) check bench/check.risp
	$(RISP) test bench/test.risp

bench: build/$(ARCH)/probe test test-risp
	$(RISP) bench/check.risp ./$< $(BENCH_LIMITS)

bench-wasm: test-wasm test-risp
	$(RISP) bench/check.risp ./wasm/probe.mjs $(BENCH_LIMITS)

proofs:
	lake build
	lake env lean Audit.lean

# Regenerate away from tracked files. Only replace them on explicit request.
regen check-asm: proofs | build
	@set -eu; for cpu in $(CPUS); do \
	  lake env lean --run Emit.lean "$$cpu" > "build/$$cpu.S"; \
	  if [ "$@" = regen ]; then cp "build/$$cpu.S" "asm/$$cpu.S"; \
	  else diff -u "asm/$$cpu.S" "build/$$cpu.S"; fi; \
	done

gpu: | build
	python3 gpu/generate.py build

test-gpu: gpu
	python3 gpu/test.py

build/areion.wasm: wasm/areion.wat | build
	$(WAT2WASM) $< -o $@

test-wasm: build/areion.wasm
	node wasm/test.mjs $<

verify: test check-asm test-risp test-gpu test-wasm
