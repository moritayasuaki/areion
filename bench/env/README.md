# Comparing language callers

[Measured results and raw samples](../BULK.md) are available for Apple M4,
Intel Xeon and AMD EPYC hosts.

Measure the same native Areion permutation from [C](c.c), [Rust](rust.rs),
[Go with cgo](go.go) and optionally [Python with ctypes](python.py).
Use this to choose a call size for a particular runtime. A single-state
call includes the language boundary and a dependent permutation. Larger
batches also expose independent AES chains and amortize the call overhead.
These measurements cannot isolate the cost of the language boundary alone.

## Run

Use a supported CPU with a C11 compiler, Make, Python 3.9+, rustc with
edition 2021 support and Go with cgo. Go 1.18 or later supports the build
flags. Run the following from the repository root.

```sh
make bench-env
make bench-env ENV_PYTHON=1 ENV_ARGS="--samples 8 --batches 1,8,9,256"
```

Use `GO=/path/to/go` or `RUSTC=/path/to/rustc` to select a compiler. The
default Go search tries `build/tools/go/bin/go` then the system PATH.
Rebuild with `make -B env-probes` after changing compilers or flags.
The default archive pairs the ordinary scalar kernel with Arm AES, RVV
Zvkned or AVX2 plus AES-NI. For host selection with Risp installed, run

```sh
make tune-wide
make ARCH=tuned WIDE=tuned bench-env
```

The default output is `build/<arch>/<wide>/env.csv`. Use
`ENV_ARGS="--output build/my-run.csv"` to keep separate runs. Each CSV
contains the CPU, OS, profile, compiler or runtime, individual timings,
execution order, output digest and medians. The units are nanoseconds per
state, nanoseconds per call and decimal MB/s of input. One state is 32 or
64 bytes. Tune again after moving to a different processor.

## Compare bulk and standalone APIs

Use `make bench-bulk` or `make ARCH=tuned WIDE=tuned bench-bulk` after
tuning. All three probes are built from the same C source. Each round
updates 256 states by default. The `c` row uses one bulk entry, `x8` uses
32 calls to the standalone eight-state kernel, and `scalar` uses 256 calls
to the standalone scalar function. This holds independent input count
and buffer layout constant. Change sizes with `ENV_ARGS="--batches 8,17,256"`.
The x8 control handles a partial group using the scalar routine.
The output is `build/<arch>/<wide>/bulk.csv`.

## Method

* Build one [assembly object](../../asm/many.S) and link it into each
  program. Python loads a shared library from that same object. The
  [C ABI](../../include/areion_many.h) has no dependency on any runtime.
* For each operation, verify batches 1, 7, 8, 9 and 17 before timing.
  The runner rotates caller order and starts a fresh process per sample.
  Each probe times only the repeated calls with a monotonic clock.
  Startup, allocation, initialization, formatting and validation are
  outside the clock. First-call costs within the loop are included.
* Default to nine samples and at least 524,288 states per sample,
  rounding up to whole batches. Each round processes the previous
  round's output in place. The default batch sizes are 1, 8 and 256.
  The working set fits in 16 KiB or less at those sizes.
* Every result must match the full C output and state count. All samples
  of the same workload must agree. The runner replaces the CSV only after
  the whole run passes. Separate assembly tests compare against published
  vectors and exercise unaligned buffers and guard pages for counts 0–257.
* Shared runners, thermal limits, CPU frequency and scheduling can affect
  results. Compare medians on the same host and inspect the raw samples.
  Avoid interpreting small differences as a ranking of languages.

## Add another language

Build a standalone executable that accepts `OP BATCH ROUNDS`. Use
`256`, `256-inverse`, `512` or `512-inverse` for the operation.
The batch range is 1–4096 and the round range is 1–10,000,000.
Allocate a 64-byte-aligned buffer and initialize byte `i`, starting
at zero, to `(29*i + 7 + floor(i/256)) mod 256`. Resolve the function
before timing. For batch 1 use the two-pointer scalar function. For all
larger batches call the corresponding `_many` function once per round,
with the same address for input and output and the batch as the count.
Return a nonzero status for invalid inputs.

Print one line with the decimal total state count, a space, decimal elapsed
nanoseconds, a space and the entire final buffer in lowercase hexadecimal.
The runner accepts extra probes directly. For example, after building
a new executable at `./my-probe`, run

```sh
make bench-env ENV_ARGS="--probe custom=./my-probe --version custom=1.0 --operations 256 512"
```

To use just C and one other caller, build the C probe for a supported
profile, then pass both executables directly. This Arm example needs no
Rust or Go installation.

```sh
make test-many build/arm64/arm64_x8/env-c
python3 bench/env/run.py --probe c=build/arm64/arm64_x8/env-c \
  --probe custom=./my-probe --profile arm64/arm64_x8 --output build/custom.csv
```
