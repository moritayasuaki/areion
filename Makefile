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

build/$(ARCH)/guards: tests/guards.c include/areion.h $(LIB)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude $< $(LIB) $(LDFLAGS) -o $@

test: build/$(ARCH)/test build/$(ARCH)/guards
	$(RUNNER) ./build/$(ARCH)/test
	$(RUNNER) ./build/$(ARCH)/guards

build/$(ARCH)/probe: bench/probe.c include/areion.h $(LIB)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude $< $(LIB) $(LDFLAGS) -o $@

test-risp:
	$(RISP) check bench/check.risp
	$(RISP) check bench/compare.risp
	$(RISP) test bench/test.risp bench/test-compare.risp

bench: build/$(ARCH)/probe test test-risp
	$(RISP) bench/check.risp ./$< $(BENCH_LIMITS)

bench-wasm: test-wasm test-risp
	$(RISP) bench/check.risp ./wasm/probe.mjs $(BENCH_LIMITS)

# Only the optional comparison downloads an external implementation.
GMO_REV := acb39e182c1af215f2421ca2f88f5e8cf9ddcf13
GMO_DIR := build/gmo
GMO_FILES := areion impl-ref dm md opp-256 opp-512
GMO_OBJS := $(addprefix build/$(ARCH)/gmo-,$(addsuffix .o,$(GMO_FILES)))
ifeq ($(ARCH),arm64)
GMO_ISA := -march=armv8-a+crypto
else ifeq ($(ARCH),x86_64)
GMO_ISA := -march=native -mtune=native
endif

.PHONY: reference compare
reference: | build
	@test -n "$(GMO_ISA)" || { echo 'GMO requires Arm64 AES or x86-64 AES-NI' >&2; exit 1; }
	@if [ ! -d "$(GMO_DIR)/.git" ]; then \
	  git clone --no-checkout https://github.com/gmo-ierae/low-latency-crypto-areion.git $(GMO_DIR) && \
	  git -C $(GMO_DIR) checkout --detach $(GMO_REV); \
	fi
	@test "$$(git -C $(GMO_DIR) rev-parse HEAD)" = $(GMO_REV) && \
	  test -z "$$(git -C $(GMO_DIR) status --porcelain)" || \
	  { echo 'Expected a clean $(GMO_DIR) at $(GMO_REV)' >&2; exit 1; }

build/$(ARCH)/gmo-%.o: reference | build/$(ARCH)
	$(CC) -O3 $(GMO_ISA) -I$(GMO_DIR)/include -c $(GMO_DIR)/ref/$*.c -o $@

build/$(ARCH)/compare-words: REF_API := -DGMO_WORDS
build/$(ARCH)/compare-words build/$(ARCH)/compare-bytes: bench/compare.c include/areion.h $(GMO_OBJS) $(LIB)
	$(CC) -O3 $(GMO_ISA) $(WARN) -std=c11 -isystem $(GMO_DIR)/ref -isystem $(GMO_DIR)/include \
	  $(REF_API) $< $(GMO_OBJS) $(LIB) $(LDFLAGS) -o $@

compare: test test-risp build/$(ARCH)/compare-words build/$(ARCH)/compare-bytes
	@set -eu; for api in words bytes; do \
	  file=build/$(ARCH)/compare-$$api.csv; \
	  $(RISP) bench/compare.risp ./build/$(ARCH)/compare-$$api > "$$file.tmp"; \
	  mv "$$file.tmp" "$$file"; echo "GMO $$api ($$file)"; \
	  awk -F, 'NR == 1 || $$2 == "median"' "$$file"; \
	done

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
