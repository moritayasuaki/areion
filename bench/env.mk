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

test-many: check-wide $(MANY_DIR)/test-many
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
	CGO_ENABLED=1 CGO_CFLAGS="-I$(CURDIR)/include" CGO_LDFLAGS="$(abspath $(MANY_LIB))" \
	  $(GO) build -trimpath -buildvcs=false -o $@ $<

.PHONY: env-probes bench-env
env-probes: $(ENV_BINS)

bench-env: test test-many env-probes
	python3 bench/env/run.py --probe c=$(MANY_DIR)/env-c --probe rust=$(MANY_DIR)/env-rust \
	  --probe go=$(MANY_DIR)/env-go --profile $(ARCH)/$(WIDE) --output $(MANY_DIR)/env.csv \
	  --version "c=$$($(CC) --version | head -1)" --version "rust=$$($(RUSTC) -V)" \
	  --version "go=$$($(GO) version)" $(ENV_ARGS)
