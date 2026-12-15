# Areion

Assembly implementations of the **Areion-256** and **Areion-512** permutations
from [Isobe et al., IACR ePrint 2023/794](https://eprint.iacr.org/2023/794).
Lean checks the CPU register programs and generates the assembly from those
same programs. [Risp](https://github.com/moritayasuaki/risp) runs timing
probes and checks optional performance limits.

**Research software.** These are public, invertible permutations. Anyone can
reverse their output. They provide no confidentiality or authentication on
their own. The hash, key-wrapping and AEAD constructions in section 4 are
outside this implementation. All backends are unaudited. The GPU kernels use
data-dependent table lookups and must only process public test inputs.

## Targets

| Target | Requirements | Directions | Validation |
| --- | --- | --- | --- |
| Arm64 | Little-endian AArch64, AES, macOS or Linux | Both | Native Apple M4, scalar, eight states and bulk |
| x86-64 | AES-NI, System V ABI or macOS | Both | Linux CI and QEMU, AES-NI and optional VEX.128 |
| x86-64 × 8 | AES-NI + AVX2, optional VAES and AVX-512F | Both | Native Linux CI, [eight-state benchmarks](bench/WIDE.md) |
| RISC-V | RV64GCV + Zvkned, VLEN ≥ 128, Linux ABI | Both | Scalar, x8 and bulk under QEMU at VLEN 128, 256 and 512 |
| WebAssembly | Standard SIMD, one exported memory, no imports | Both | Node.js |
| AMD GPU | CDNA 2 or 3, gfx90a or gfx942, wave64 | Forward | Assembled, linked, round loops simulated |
| NVIDIA GPU | Ampere through Blackwell, PTX 7.0 | Forward | Assembled with ptxas, round loops simulated |

No physical GPU run has been verified. The CPU build selects one target,
with no runtime feature detection. Check hardware support before calling it.
The WebAssembly module offers a separate path for SIMD runtimes on machines
without hardware AES. Actual coverage depends on the devices and runtimes.

## Build and use

On a supported CPU, GNU Make, a C11 compiler, an assembler and `ar` are
sufficient. The CPU permutation routines are entirely assembly. C provides
the interface, tests and clock probe.

```sh
make test
```

This builds `build/<arch>/libareion.a` and runs the test suite. Include
[areion.h](include/areion.h) and link the archive. For example, on Apple Silicon
link with `cc -Iinclude example.c build/arm64/libareion.a`.

```c
#include <string.h>
#include "areion.h"

int main(void) {
    uint8_t input[32] = {0}, state[32];
    areion256(state, input);
    areion256_inverse(state, state);
    return memcmp(input, state, sizeof input) != 0;
}
```

The destination comes first. Supply exactly one complete readable state and
space for a complete writable state, 32 or 64 bytes. Buffers may be unaligned,
identical, partially overlapping or disjoint. The 512-bit entry points are
`areion512` and `areion512_inverse`. The WebAssembly exports take the same
arguments as byte offsets into `memory`. See the [GPU guide](gpu/README.md)
for kernel generation, launch constraints and device tests.

## Tune for a CPU generation

On the target machine, install [Risp](#measure-performance) and Python 3.9+
and run `make tune`. Link **`build/tuned/libareion.a`**. The command builds
and tests a static library for this host. Run `make ARCH=tuned bench`
to time the selected forward routines or `make ARCH=tuned compare` on Arm
or x86 to compare all four with GMO. Rerun `make tune` when moving to another
processor or changing the assembly. No timing loop or CPU probe runs in the
permutation itself.

| Native build | How the schedule is chosen |
| --- | --- |
| Arm64 with AES | Compare fused rounds (`arm64`) with the original schedule (`arm64_base`). The fused version is the ordinary Arm build. |
| x86-64 with AES-NI | Start with `x86_64`, the ordinary build. Test `x86_vex` only if CPUID reports AES, AVX and OSXSAVE and XCR0 enables XMM and YMM state. |
| RISC-V with Zvkned | One schedule uses a fixed 128-bit AES group at every supported VLEN. The constant pointer advances or retreats 16 bytes per round. |

The tuner chooses each of the four functions separately. It uses the new
schedule if it wins at least eight of ten pairs and the median paired
speedup is at least 1.02×. Otherwise it keeps the baseline. These are
conservative build heuristics for single-state latency. Run on a quiet host.
See the [measurements and generation checks](bench/README.md).

For reproducible builds, select a profile explicitly, for example
`make ARCH=arm64_base test` or `make ARCH=x86_vex test`. The latter uses
128-bit three-operand AES instructions. AVX2 and the separate VAES feature
bit are unnecessary for these encodings. See the AES instruction entries in
the [Intel manual](https://cdrdv2-public.intel.com/843847/253666-sdm-vol-2a-dec-24.pdf#page=165)
and [AMD manual](https://www.amd.com/content/dam/amd/en/documents/processor-tech-docs/programmer-references/26568.pdf#page=81).
Explicit profiles assume the target supports them. Arm and RISC-V builds
also assume their listed ISA extensions are available.

## Process any number of independent states

Use [areion_many.h](include/areion_many.h) for contiguous arrays. Run
`make test-many` to build and check `build/<arch>/<wide>/libareion_many.a`.
Link this archive alone. It includes the scalar, eight-state and count-based
functions. The count is in **states**, each 32 or 64 bytes. The ranges must
fit in the address space and be identical or disjoint. No alignment is
required. A zero count allows null pointers.

```c
#include "areion_many.h"

void permute_array(uint8_t *states, size_t count) {
    areion256_many(states, states, count);
}
```

The assembly processes groups of eight and a scalar tail in one call.
Branch decisions use the public count and, on RISC-V, vector length.
Default wide profiles are `arm64_x8`, `riscv64_x8` and `x86_avx2`.
On x86 the bulk archive requires at least AES-NI and AVX2. For an older
AES-NI processor use the original scalar archive.

Run **`make bench-env`** to measure C, Rust and Go against the same assembly.
Add `ENV_PYTHON=1` for Python with ctypes. The [language benchmark guide](bench/env/README.md)
covers tuning, adding a caller and reading the results. Use `make bench-bulk`
to compare one bulk call with C loops over the scalar and x8 routines.
See [measurements on Apple M4, Intel Xeon and AMD EPYC](bench/BULK.md) for results and raw data.

## Eight independent states on Intel, AMD, Arm and RISC-V

When eight inputs are ready together, use the separate
[batch interface](include/areion_x8.h). Each call processes exactly eight
consecutive states in the usual byte order. Supply 256 bytes per buffer
for Areion-256 or 512 bytes for Areion-512. Buffers may be unaligned but
must be identical or disjoint. The count-based interface above handles any remainder.

With Risp and Python installed, run `make tune-wide`.
This builds and tests the ordinary single-state archive, compares compatible
batch profiles with eight independent calls to those single-state functions,
then tests **`build/tuned/libareion_x8.a`** and
**`build/tuned/tuned/libareion_many.a`**. No external reference
is required. Run `make compare-wide` to include the pinned GMO vector
API on Arm and x86, plus the original AES-NI functions on x86.
See the [throughput report](bench/WIDE.md) for the method and raw samples.

```c
#include "areion_x8.h"

void permute_eight(uint8_t states[8 * 32]) {
    areion256_x8(states, states);
}
```

| Static build | Instructions and parallelism |
| --- | --- |
| `make wide WIDE=arm64_x8` | Eight 256-bit states or two groups of four 512-bit states share round constants and interleave AES rounds. |
| `make wide WIDE=riscv64_x8` | Public gather and scatter offsets pack four states at VLEN 128, eight at VLEN 256 or higher. |
| `make wide WIDE=x86_avx2` | AVX2 packs and splits 32-byte transfers. Four AES-NI chains run together, twice. |
| `make wide WIDE=x86_vaes256` | Four YMM groups each process two independent states using VAES. |
| `make wide WIDE=x86_vaes512` | Two ZMM groups each process four independent states using AVX-512F and VAES. |

Static builds produce `build/<profile>/libareion_x8.a`. On x86 the host tuner
checks CPUID and OS-enabled vector state before testing each candidate.
Its choices apply to the current host. Explicit builds and linked functions
perform no runtime CPU check. The single-state ABI is unchanged.
VAES-512 holds the round constants in registers across groups. The AVX2
and VAES-256 routines cache two constants for Areion-256.

## Check the implementation

| Command | Additional tools | What it checks |
| --- | --- | --- |
| `make test` | None | Published vectors, overlaps, canaries, guard pages, read-only input and round trips |
| `make check-asm` | Lean via [elan](https://github.com/leanprover/elan) | Proofs, axiom audit and exact regeneration of all CPU sources |
| `make test-wasm` | WABT and Node.js | WebAssembly vectors, buffer layouts and exhaustive substitution checks |
| `make test-gpu` | Python 3.9+ | Generate AMD and NVIDIA assembly and simulate their round loops |
| `make test-wide` | Supported CPU | x8 and bulk, counts 0 to 257, alignments, round trips and guard pages |
| `make test-tune` | Python 3.9+ | CPU feature decisions, timing thresholds and assembly selection |
| `make test-risp` | Risp | Parser, median and threshold behavior |
| `make verify` | All of the above | All checks on the current host |

Use `make regen` after changing [the register programs](Areion/Program.lean)
or the emitters ([single](Emit.lean), [x86](EmitWide.lean), [Arm](EmitArmWide.lean),
[RISC-V](EmitRVWide.lean) and [bulk](Areion/Stream.lean)). The build pins Lean in `lean-toolchain` and
requires no third-party Lean packages. The test vectors come from
[Appendix B.1–B.2 of the paper](https://eprint.iacr.org/2023/794.pdf#page=47)
and also appear in [draft-sakemi-areion-01](https://www.ietf.org/archive/id/draft-sakemi-areion-01.html#appendix-B).
Independent development checks used the
[GMO reference implementation](https://github.com/gmo-ierae/low-latency-crypto-areion/tree/acb39e182c1af215f2421ca2f88f5e8cf9ddcf13).

### What Lean proves

* [AES](Areion/AES.lean) defines byte substitution over GF(2⁸), row shifts
  and column mixing, with proofs of both inverse directions.
* [Spec](Areion/Spec.lean) defines the rounds and proves that following
  either permutation by its inverse, in either order, restores every input.
* [Proof](Areion/Proof.lean) interprets each CPU register schedule and
  proves agreement with the specification for every input, width, direction
  and CPU. The proof includes register rotation, round-key order and
  the intermediate representations used by the fused Arm forward rounds
  and the x86 VEX 512-bit inverse.
  [Program](Areion/Program.lean) checks the RISC-V constant stride and the
  single round-key operand used for each folded VEX memory load.
* [Wide](Areion/Wide.lean) proves that each modeled x8 output depends only
  on its corresponding input, including the expanded inverse MixColumns
  on YMM and ZMM. It checks the AVX-512 shuffle layouts, logical byte coverage
  and disjoint offsets of all eight states under the batch contract. The CPU
  trace theorems below cover the single-state routines.
* [Many](Areion/Many.lean) proves the decomposition into groups and a
  tail, index coverage and bounds for a nonempty group in a fitting array.
  [Arm](EmitArmWide.lean) checks scratch reuse, instruction order within
  each lane and word offsets. [RISC-V](EmitRVWide.lean) checks the public
  indices and proves that removing redundant forward copies preserves the
  register result. [x86](EmitWide.lean) checks the constant registers.
* [Safety](Areion/Safety.lean) proves the transfer plans touch exactly one
  state's bytes. A snapshot followed by writes preserves every byte outside
  the destination, including when the source and destination overlap.
* [EndToEnd](Areion/EndToEnd.lean) combines the CPU register and memory
  models. Every byte written equals the corresponding specification byte
  computed from the original little-endian input.
* [NoWrap](Areion/NoWrap.lean) checks the same transfers using modular
  64-bit addresses. A buffer may end at the last addressable byte. The
  theorem requires the complete state to fit, with permission for every byte.
* [Trace](Areion/Trace.lean) checks that every operand is initialized and
  each constant lookup succeeds. Changing input bytes or scratch values
  preserves the ordered CPU operations, register choices, data addresses
  and return event for a fixed routine and public addresses.
* [Contract](Areion/Contract.lean) proves a single permitted trace works for
  all inputs and the result agrees with modular execution at every address.
  This includes all 16 bytes of each constant load. The table is a separate
  immutable area. CPU buffers may overlap each other.
* [Portable](Areion/Portable.lean) proves that the modeled WebAssembly
  rounds and GPU forward arithmetic agree with the specification. The GPU
  proof starts from the AES model's substituted and shifted bytes.
* [Batch](Areion/Batch.lean) checks GPU grid coverage, the 32-bit thread
  index, wide offsets, table bounds and separation between output states.
  It assumes the launch contract and the active-thread guard.

The CPU trace observes the modeled operations and addresses, excluding
data values. It assumes valid buffers, the stated calling convention and
atomic AES instructions with data-independent observations. This property
does not apply to GPU table accesses. The model trusts the text emitter,
assembler, linker and execution environment. The proofs do not cover object
code, the full WebAssembly or GPU programs, timing leakage or cryptographic
security. [Audit.lean](Audit.lean) rejects unexpected axioms in the main results.

## Measure performance

Use `make compare` to run all four operations against the pinned GMO
reference implementation on Arm64 or x86-64. See the [comparison report](bench/README.md)
for both reference entry points, paired timing data and reproduction steps.

Install the [Risp interpreter](https://github.com/moritayasuaki/risp) and
put `risp` on PATH. On Ubuntu install `libcurl4-openssl-dev` and
`libsqlite3-dev` first. The first command below installs the revision used in CI.

```sh
cargo install --locked --git https://github.com/moritayasuaki/risp --rev 5325c27771397a5d4dabbac9db8e749988c95fa0 risp-interpreter
make bench
```

The Risp checker takes the median of seven independent samples per width.
Each CPU sample warms up for 4,096 calls and times one million dependent,
in-place forward permutations using a monotonic clock. The output reports
nanoseconds per call and decimal MB/s. Compare measurements on the same
machine under similar load. For a regression check, set two upper limits in
nanoseconds, 256 first and 512 second. For example,
`make bench BENCH_LIMITS="40 50"` fails if either median exceeds its limit.
Choose limits based on the host's measured baseline.

Run `make bench-wasm` to measure dependent calls from Node.js into the SIMD
module. Each sample includes 4,096 calls after 1,024 warmup calls. Use
[the device probes](gpu/README.md#optional-device-checks-and-measurement)
for batch throughput on an AMD or NVIDIA GPU.
