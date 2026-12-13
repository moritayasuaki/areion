# GPU permutations

`generate.py` emits two forward kernels, `areion256` and `areion512`, for AMD
CDNA 2 (`gfx90a`, wave64) and NVIDIA Ampere (PTX 7.0, `sm_80`). Each thread
permutes one whole state. The assembly generators share their register
schedule, round constants and AES table. Neither path requires a GPU C compiler.

**Research only.** The AES lookup addresses depend on state bytes. Keep
secrets out of these kernels. Lean checks the [round arithmetic](../Areion/Portable.lean)
and [batch indexing](../Areion/Batch.lean) under the assumptions below.
The generator, emitted GPU instructions and device runtime remain unverified.

## Generate and check

Run from the repository root with Python 3.9 or later.

```sh
python3 gpu/generate.py build
python3 gpu/test.py
```

The test interprets the arithmetic and table loads in the emitted round
loops for one active thread. It compares both widths and both targets with
the zero and counting inputs in [draft-sakemi-areion-01, Appendix B](https://www.ietf.org/archive/id/draft-sakemi-areion-01.html#appendix-B).
The simulator assumes input words already reside in registers. GPU launch,
bounds masking, global input/output accesses, instruction scheduling and
the resulting machine code still need validation on physical devices.

### AMD

Use Clang with the AMDGPU backend and the ELF linker from LLVM or ROCm.

```sh
clang --target=amdgcn-amd-amdhsa -mcpu=gfx90a -c build/areion-gfx90a.s -o build/areion-gfx90a.o
ld.lld -shared build/areion-gfx90a.o -o build/areion.hsaco
```

The HSA code object uses the v5 ABI. Kernel argument storage is 24 bytes
with 8-byte alignment. The last four bytes are padding. The kernel reads
the argument pointer from `s[0:1]`, the group index from `s2` and the local
thread index from `v0`.

### NVIDIA

Assemble with the CUDA Toolkit.

```sh
ptxas -arch=sm_80 build/areion.ptx -o build/areion.cubin
```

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
dynamic loader. The probe uses the first visible device. These commands
exercise the HIP and CUDA paths respectively.

```sh
AREION_GPU=amd risp bench/check.risp ./gpu/probe.py
AREION_GPU=nvidia risp bench/check.risp ./gpu/probe.py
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

The kernels have been assembled and the scalar tests have passed.
The device path still needs a run on supported hardware.
