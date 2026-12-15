# Combined assembly archive for a specific scalar/x8 pair.
MANY_DIR := build/$(ARCH)/$(WIDE)
MANY_LIB := $(MANY_DIR)/libareion_many.a

.PHONY: many test-many
many: $(MANY_LIB)

$(MANY_DIR):
	mkdir -p $@

$(MANY_DIR)/many.o: asm/many.S $(SRC) $(WIDE_SRC) | $(MANY_DIR)
	$(CC) $(CPPFLAGS) $(ASFLAGS) -I. -DAREION_SCALAR='"$(SRC)"' -DAREION_EIGHT='"$(WIDE_SRC)"' -c $< -o $@

$(MANY_LIB): $(MANY_DIR)/many.o
	$(AR) rcs $@ $<

$(MANY_DIR)/test-many: tests/many.c include/areion.h include/areion_many.h $(MANY_LIB)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude $< $(MANY_LIB) $(LDFLAGS) -o $@

$(MANY_DIR)/test-vectors: tests/test.c include/areion.h $(MANY_LIB)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude $< $(MANY_LIB) $(LDFLAGS) -o $@

test-many: check-wide $(MANY_DIR)/test-many $(MANY_DIR)/test-vectors
	$(RUNNER) ./$(MANY_DIR)/test-vectors
	$(RUNNER) ./$(MANY_DIR)/test-many

GO ?= $(if $(wildcard build/tools/go/bin/go),$(CURDIR)/build/tools/go/bin/go,go)
RUSTC ?= rustc
ENV_HEADERS := include/areion.h include/areion_many.h
ENV_BINS := $(addprefix $(MANY_DIR)/env-,c rust go)

$(MANY_DIR)/env-c: bench/env/c.c $(ENV_HEADERS) $(MANY_LIB)
	$(CC) $(CPPFLAGS) $(CFLAGS) $(WARN) -std=c11 -Iinclude $< $(MANY_LIB) $(LDFLAGS) -o $@

$(MANY_DIR)/env-rust: bench/env/rust.rs $(MANY_LIB)
	$(RUSTC) --edition=2021 -O $< -L native=$(MANY_DIR) -l static=areion_many -o $@

$(MANY_DIR)/env-go: bench/env/go.go $(ENV_HEADERS) $(MANY_LIB)
	CGO_ENABLED=1 CGO_CFLAGS="-I$(CURDIR)/include" \
	  $(GO) build -trimpath -buildvcs=false -ldflags="-linkmode=external -extldflags=$(abspath $(MANY_LIB))" -o $@ $<

ifeq ($(ENV_PYTHON),1)
ENV_BINS += $(MANY_DIR)/env-python
ENV_EXTRA := --probe python=$(MANY_DIR)/env-python --version "python=$(shell python3 --version)"
endif

$(MANY_DIR)/libareion_many.so: $(MANY_DIR)/many.o
	$(CC) $(if $(filter Darwin,$(shell uname -s)),-dynamiclib,-shared) $< $(LDFLAGS) -o $@

$(MANY_DIR)/env-python: bench/env/python.py $(MANY_DIR)/libareion_many.so
	cp $< $@
	chmod +x $@

.PHONY: env-probes bench-env test-env
test-env:
	python3 bench/env/test_run.py

env-probes: $(ENV_BINS)

bench-env: test test-many test-env env-probes
	python3 bench/env/run.py --probe c=$(MANY_DIR)/env-c --probe rust=$(MANY_DIR)/env-rust \
	  --probe go=$(MANY_DIR)/env-go --profile $(ARCH)/$(WIDE) --output $(MANY_DIR)/env.csv \
	  --version "c=$$($(CC) --version | head -1)" --version "rust=$$($(RUSTC) -V)" \
	  --version "go=$$($(GO) version)" $(ENV_EXTRA) $(ENV_ARGS)
