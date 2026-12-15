HOST_ARCH := $(shell uname -m | sed 's/^aarch64$$/arm64/')
ARCH ?= $(HOST_ARCH)
ISA := $(if $(filter tuned,$(ARCH)),$(HOST_ARCH),$(ARCH))
CFLAGS ?= -O3
ASFLAGS ?=
ifeq ($(ISA),riscv64)
ASFLAGS += -march=rv64gcv_zvkned
endif
WARN := -Wall -Wextra -Werror -pedantic
OBJ := build/$(ARCH)/areion.o
LIB := build/$(ARCH)/libareion.a
WAT2WASM ?= $(if $(wildcard build/tools/wabt/bin/wat2wasm),build/tools/wabt/bin/wat2wasm,wat2wasm)
RISP ?= risp
CPUS := arm64 arm64_base x86_64 x86_vex riscv64
WIDE_CPUS := arm64_x8 riscv64_x8 x86_avx2 x86_vaes256 x86_vaes512

.PHONY: all test bench bench-wasm test-risp proofs regen check-asm gpu test-gpu test-wasm verify
all: $(LIB)

build build/$(ARCH):
	mkdir -p $@

SRC := $(if $(filter tuned,$(ARCH)),build/tuned/areion.S,asm/$(ARCH).S)
$(OBJ): $(SRC) | build/$(ARCH)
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

# Compare two assembly schedules at identical ABI and clock settings.
BASE_arm64 := arm64_base
BASE_x86_vex := x86_64
BASE := $(BASE_$(ARCH))
ifneq ($(BASE),)
build/$(ARCH)/baseline.S: asm/$(BASE).S | build/$(ARCH)
	sed 's/SYM(areion/SYM(baseline_areion/g' $< > $@

build/$(ARCH)/baseline.o: build/$(ARCH)/baseline.S
	$(CC) $(CPPFLAGS) $(ASFLAGS) -c $< -o $@

build/$(ARCH)/compare-profiles: bench/compare.c include/areion.h build/$(ARCH)/baseline.o $(LIB)
	$(CC) $(CPPFLAGS) -O3 $(WARN) -std=c11 -DPROFILE_BASELINE $< build/$(ARCH)/baseline.o $(LIB) $(LDFLAGS) -o $@

.PHONY: compare-profiles
compare-profiles: test test-risp build/$(ARCH)/compare-profiles
	@echo "$(ARCH) vs $(BASE)"
	$(RISP) bench/compare.risp ./build/$(ARCH)/compare-profiles > build/$(ARCH)/compare-profiles.csv.tmp
	mv build/$(ARCH)/compare-profiles.csv.tmp build/$(ARCH)/compare-profiles.csv
	@awk -F, 'NR == 1 || $$2 == "median"' build/$(ARCH)/compare-profiles.csv
endif

build/x86-profile: bench/x86-profile.c | build
	$(CC) -O2 $(WARN) -std=c11 $< -o $@

.PHONY: test-tune tune
test-tune: build/x86-profile
	./build/x86-profile --self-test
	python3 bench/test_tune.py

# Native only. No probe, dispatch or timing code enters the archive.
tune: test-tune
	@set -eu; \
	case "$(HOST_ARCH)" in \
	  arm64) profile=arm64; base=arm64_base ;; \
	  x86_64) profile=$$(./build/x86-profile) || { echo 'AES-NI required' >&2; exit 1; }; base=x86_64 ;; \
	  riscv64) profile=riscv64; base=riscv64 ;; \
	  *) echo 'Unsupported native CPU' >&2; exit 1 ;; \
	esac; \
	mkdir -p build/tuned; \
	if [ "$$profile" = "$$base" ]; then \
	  echo "Using the only compatible profile, $$base"; \
	  cp asm/$$base.S build/tuned/areion.S; \
	else \
	  $(MAKE) ARCH=$$profile compare-profiles; \
	  python3 bench/tune.py asm/$$base.S asm/$$profile.S \
	    build/$$profile/compare-profiles.csv build/tuned/areion.S; \
	fi
	$(MAKE) ARCH=tuned test

# Only the optional comparison downloads an external implementation.
GMO_REV := acb39e182c1af215f2421ca2f88f5e8cf9ddcf13
GMO_DIR := build/gmo
GMO_FILES := areion impl-ref dm md opp-256 opp-512
GMO_OBJS := $(addprefix build/$(ARCH)/gmo-,$(addsuffix .o,$(GMO_FILES)))
ifneq ($(filter arm64 arm64_base,$(ISA)),)
GMO_ISA := -march=armv8-a+crypto
else ifneq ($(filter x86_64 x86_vex,$(ISA)),)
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

# The batch ABI is separate. Never execute a profile before checking OS/CPU
# support. A static cross build of a specified profile only needs "make wide".
WIDE ?= $(if $(filter arm64 arm64_base,$(ISA)),arm64_x8,$(if $(filter riscv64,$(ISA)),riscv64_x8,x86_avx2))
WIDE_DIR := build/$(WIDE)
WIDE_LIB := $(WIDE_DIR)/libareion_x8.a
WIDE_SRC := $(if $(filter tuned,$(WIDE)),build/tuned/areion_x8.S,asm/$(WIDE).S)

.PHONY: wide test-wide test-x8 tune-wide compare-wide time-x8 time-x8-gmo
wide: $(WIDE_LIB)

$(WIDE_LIB): $(WIDE_SRC)
	mkdir -p $(WIDE_DIR)
	$(CC) $(CPPFLAGS) $(ASFLAGS) -c $< -o $(WIDE_DIR)/x8.o
	$(AR) rcs $@ $(WIDE_DIR)/x8.o

.PHONY: check-wide
check-wide: build/x86-profile
ifneq ($(filter x86_%,$(ISA)),)
	@if [ "$(WIDE)" != tuned ]; then \
	  $(RUNNER) ./build/x86-profile --wide | grep -Fx "$(WIDE)" || \
	    { echo 'Unsupported x8 instructions on this CPU/OS' >&2; exit 1; }; \
	fi
endif

test-x8: wide $(LIB) check-wide
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude tests/wide.c $(WIDE_LIB) $(LIB) $(LDFLAGS) -o $(WIDE_DIR)/test-x8
	$(RUNNER) ./$(WIDE_DIR)/test-x8

test-wide: build/x86-profile $(LIB)
	@set -eu; profiles=$(if $(filter x86_%,$(ISA)),$$($(RUNNER) ./build/x86-profile --wide),$(WIDE)); \
	if [ -z "$$profiles" ]; then echo "No compatible x8 profiles"; fi; \
	for p in $$profiles; do $(MAKE) WIDE=$$p test-x8 test-many; done

define time_pairs
	$(RISP) bench/compare.risp ./$(WIDE_DIR)/$(1) > $(WIDE_DIR)/$(1).csv.tmp
	mv $(WIDE_DIR)/$(1).csv.tmp $(WIDE_DIR)/$(1).csv
	@awk -F, 'NR == 1 || $$2 == "median"' $(WIDE_DIR)/$(1).csv
endef

BATCH_PAIR := $(if $(filter x86_64,$(ARCH)),compare-x8-aesni,compare-x8)
time-x8: test-x8
	@echo "$(WIDE) vs $(ARCH) scalar assembly"
	$(CC) -O3 $(WARN) -std=c11 -DWIDE bench/compare.c $(WIDE_LIB) $(LIB) $(LDFLAGS) -o $(WIDE_DIR)/$(BATCH_PAIR)
	$(call time_pairs,$(BATCH_PAIR))

time-x8-gmo: test-x8 $(GMO_OBJS)
	@echo "$(WIDE) vs GMO direct"
	$(CC) -O3 $(GMO_ISA) $(WARN) -std=c11 -isystem $(GMO_DIR)/ref -isystem $(GMO_DIR)/include \
	  -DWIDE -DGMO_WORDS bench/compare.c $(WIDE_LIB) $(GMO_OBJS) $(LDFLAGS) -o $(WIDE_DIR)/compare-x8-gmo
	$(call time_pairs,compare-x8-gmo)

tune-wide: build/x86-profile
ifeq ($(HOST_ARCH),x86_64)
	@set -eu; profiles=$$(./build/x86-profile --wide); \
	test -n "$$profiles" || { echo 'x8 requires AES and AVX2 on x86-64' >&2; exit 1; }; \
	$(MAKE) tune; \
	for p in $$profiles; do $(MAKE) ARCH=tuned WIDE=$$p time-x8; done; \
	python3 bench/tune_wide.py $$profiles
else
	$(MAKE) tune
	$(MAKE) ARCH=tuned WIDE=$(HOST_ARCH)_x8 time-x8
	cp asm/$(HOST_ARCH)_x8.S build/tuned/areion_x8.S
endif
	$(MAKE) ARCH=tuned WIDE=tuned test-x8 test-many

compare-wide: tune-wide
ifeq ($(HOST_ARCH),x86_64)
	@set -eu; for p in $$(./build/x86-profile --wide); do \
	  $(MAKE) ARCH=x86_64 WIDE=$$p time-x8; \
	  $(MAKE) ARCH=tuned WIDE=$$p time-x8-gmo; \
	done
else ifeq ($(HOST_ARCH),arm64)
	$(MAKE) ARCH=tuned WIDE=arm64_x8 time-x8-gmo
endif

include bench/env.mk

proofs:
	lake build
	lake env lean Audit.lean

# Regenerate away from tracked files. Only replace them on explicit request.
regen check-asm: proofs | build
	@set -eu; for cpu in $(CPUS) $(WIDE_CPUS); do \
	  case "$$cpu" in arm64_x8) emitter=EmitArmWide.lean ;; riscv64_x8) emitter=EmitRVWide.lean ;; x86_avx2|x86_vaes*) emitter=EmitWide.lean ;; *) emitter=Emit.lean ;; esac; \
	  lake env lean --run "$$emitter" "$$cpu" > "build/$$cpu.S"; \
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
	node wasm/test-sbox.mjs "$(WAT2WASM)"

verify: test test-tune test-env test-wide check-asm test-risp test-gpu test-wasm
