# GPU permutations

`generate.py` emits two forward kernels, `areion256` and `areion512`. Each thread
permutes one whole state. Both generators share the register schedule,
round constants and AES table. Neither path requires a GPU C compiler.

| GPU family | Assembly or cubin target |
| --- | --- |
| AMD CDNA 2 | `gfx90a` (wave64) |
| AMD CDNA 3 | `gfx942` (wave64) |
| NVIDIA Ampere | `sm_80`, `sm_86`, `sm_87` |
| NVIDIA Ada | `sm_89` |
| NVIDIA Hopper | `sm_90` |
| NVIDIA Blackwell | `sm_100`, `sm_120` |

**Research only.** The AES lookup addresses depend on state bytes. Keep
secrets out of these kernels. Lean checks the [round arithmetic](../Areion/Portable.lean)
and [batch indexing](../Areion/Batch.lean) under the assumptions below.
The generator, emitted GPU instructions and device runtime remain unverified.

## Round schedule

Each AES step issues all 16 table lookups before using the results. The
round consumes each input before overwriting its registers and packs
the four S-box bytes of each final-round column with three byte
permutations. AMD uses a byte-selecting shift for each table offset
and waits once per AES step. PTX uses a wide multiply-add for the
address and three-input XORs for MixColumns.

The table counts emitted instructions per round, including loop control
and the branch. The baseline is the [previous generator](https://github.com/moritayasuaki/areion/blob/f12bdfe/gpu/generate.py).
The two AMD byte selector constants are loaded once outside the loop.

| Target | Areion-256 before → after | Areion-512 before → after |
| --- | ---: | ---: |
| AMD `gfx90a`, `gfx942` | 225 → 139 | 361 → 212 |
| AMD `vmcnt(0)` waits included above | 8 → 2 | 12 → 3 |
| NVIDIA PTX | 252 → 160 | 400 → 240 |

PTX instructions can expand or combine during assembly. These static
counts do not measure device throughput.

## Generate and check

Run from the repository root with Python 3.9 or later.

```sh
python3 gpu/generate.py build
python3 gpu/test.py
```

The test interprets the arithmetic and table loads in the emitted round
loops for one active thread. It rejects AMD load results used before the
matching wait and checks both widths in both AMD sources
and the shared PTX against the zero and counting inputs in [draft-sakemi-areion-01, Appendix B](https://www.ietf.org/archive/id/draft-sakemi-areion-01.html#appendix-B).
The simulator assumes input words already reside in registers. GPU launch,
bounds masking, global input/output accesses, instruction scheduling and
the resulting machine code still need validation on physical devices.

### AMD

Use Clang with the AMDGPU backend and the ELF linker from LLVM or ROCm.
The target in the assembly and HSA metadata must match `-mcpu`. The
`gfx942` descriptor omits the flat scratch reservation because this
target has architected flat scratch.

```sh
for target in gfx90a gfx942; do
  clang --target=amdgcn-amd-amdhsa-unknown -mcpu="$target" -c "build/areion-$target.s" -o "build/areion-$target.o"
  ld.lld -shared "build/areion-$target.o" -o "build/areion-$target.hsaco"
done
```

The HSA code object uses the v5 ABI. Kernel argument storage is 24 bytes
with 8-byte alignment. The last four bytes are padding. The kernel reads
the argument pointer from `s[0:1]`, the group index from `s2` and the local
thread index from `v0`.

### NVIDIA

The shared PTX 7.0 source declares `sm_80` as its minimum target. With a
[CUDA 12.8 toolkit](https://docs.nvidia.com/cuda/archive/12.8.1/cuda-compiler-driver-nvcc/index.html)
or another toolkit supporting all seven targets, run

```sh
python3 gpu/generate.py build --ptxas ptxas
```

This invokes `ptxas -O3 -v` separately for each architecture and writes
`build/areion-<target>.cubin` for each NVIDIA target in the table.
The assembler chooses the native schedule and reports register use and
spills. To build just one target, use the corresponding
`-arch` value, for example

```sh
ptxas -arch=sm_80 build/areion.ptx -o build/areion.cubin
```

### Assembler resource checks

For the **previous schedule**, in the [CUDA 12.8 build](https://github.com/moritayasuaki/areion/actions/runs/49208361452/job/151381980812)
both kernels used zero bytes of stack and zero spill loads or stores on
all seven targets. The register counts below are per thread. Compiler
versions can change them. Device measurements are needed to evaluate
occupancy and throughput.

| Target | 256 registers | 512 registers |
| --- | ---: | ---: |
| `sm_80` | 32 | 48 |
| `sm_86`, `sm_87` | 50 | 63 |
| `sm_89` | 40 | 47 |
| `sm_90`, `sm_100` | 32 | 47 |
| `sm_120` | 37 | 47 |

## Launch contract

Load the corresponding module using a compatible HIP or CUDA runtime.
Select the symbol by name and pass these three arguments in order.

| Offset | Argument | Type |
| --- | --- | --- |
| 0 | `output` | 64-bit device pointer to writable states |
| 8 | `input` | 64-bit device pointer to readable states |
| 16 | `count` | Unsigned 32-bit number of states |

Use contiguous, 16-byte-aligned buffers. Each must hold at least `count`
times 32 or 64 bytes depending on the chosen width. A block's bytes
retain the order of the published vectors. Buffers can be identical or
disjoint. Other overlaps risk a race between threads.

Use a one-dimensional grid of `ceil(count / 64)` groups with exactly
`(64, 1, 1)` threads per group, subject to device grid limits. Compute the
grid size in 64-bit arithmetic and skip the launch for an empty batch.
Threads with indices at or above `count` skip all state reads and writes.

## Optional device checks and measurement

On 64-bit Linux with a matching GPU, assemble and link the appropriate
module above. Run the check from the repository root with Python 3.9+
and the ROCm HIP runtime or the NVIDIA CUDA driver available to the
dynamic loader. The probe uses the first visible device. Set
`AREION_GPU_MODULE` to the matching code object. The default paths remain
`build/areion.hsaco` for AMD and `build/areion.cubin` for NVIDIA.

```sh
AREION_GPU=amd AREION_GPU_MODULE=build/areion-gfx942.hsaco risp bench/check.risp ./gpu/probe.py
AREION_GPU=nvidia AREION_GPU_MODULE=build/areion-sm_89.cubin risp bench/check.risp ./gpu/probe.py
```

Each probe first launches 65 states in two groups. It checks both
published outputs in separate buffers and in place, including the 63
inactive states that must stay untouched. A mismatch, missing module
or driver error stops the checker. For a single width without Risp,
run e.g. `AREION_GPU=amd ./gpu/probe.py 256`. It prints two integers,
the number of processed states and the elapsed nanoseconds.

After one warmup launch, GPU events measure eight launches of 262,144
states each with public random inputs already resident on the device.
The checker reports the median of seven samples. Read `ns/call` here as
the amortized time per state in a batch. This measures aggregate device
throughput and excludes host transfers. The CPU probe uses a serial
dependency chain, so its per-call timing answers a different question.

Both AMD targets have been assembled and linked. All three source files
passed the scalar tests. No physical GPU has been tested. Target selection
alone gives no evidence of a speedup.
