# Areion CPU comparison

See [bulk calls and language runtimes](BULK.md) for the latest CPU,
WebAssembly and caller benchmarks.

For eight independent states per call, see the [AVX2 and VAES throughput report](WIDE.md).

Run `make compare` on an Arm64 AES or x86-64 AES-NI host with Git, a C11
compiler and [Risp](https://github.com/moritayasuaki/risp). The first run
fetches [GMO Cybersecurity by Ierae's C reference](https://github.com/gmo-ierae/low-latency-crypto-areion/tree/acb39e182c1af215f2421ca2f88f5e8cf9ddcf13)
into the ignored `build/gmo` directory. The build checks the revision and
requires a clean checkout. The standard `make verify` works offline with
its usual prerequisites.

## Tuning results on Apple M4

On 2026-12-14 the fused Arm schedule won all 20 forward timing pairs
against the [previous assembly](https://github.com/moritayasuaki/areion/tree/c24c19eebb51f55fd55ed513db27567c48a9072a/asm).
It combines the XOR at the end of a round with the next round's first AES
substitution. The inverse routines have identical instructions in both
profiles, so their small timing differences show run-to-run variation.

| Operation | Fused ns | Previous ns | Previous / fused | Wins |
| --- | ---: | ---: | ---: | ---: |
| 256 forward | 17.37 | 23.40 | 1.354× | 10/10 |
| 512 forward | 20.45 | 26.81 | 1.306× | 10/10 |
| 256 inverse | 16.25 | 16.38 | 1.013× | 6/10 |
| 512 inverse | 28.34 | 28.28 | 0.997× | 5/10 |

[Profile pairs](results/m4-fused-profiles.csv) from `make compare-profiles`.
The following two comparisons used `make compare` in the same session,
macOS 27.2.1 and Apple Clang 21.0.0. Each column pair comes from its own
run. Speedups use medians of paired ratios.

| Operation | Fused ns | GMO direct ns | Speedup | Fused ns | GMO bytes ns | Speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 256 forward | 17.31 | 19.46 | 1.136× | 17.69 | 22.65 | 1.283× |
| 512 forward | 20.45 | 21.40 | 1.046× | 20.20 | 25.07 | 1.238× |
| 256 inverse | 16.81 | 18.81 | 1.120× | 16.13 | 23.56 | 1.463× |
| 512 inverse | 28.54 | 30.11 | 1.051× | 28.17 | 34.04 | 1.200× |

[Direct pairs](results/m4-fused-words.csv) and
[byte API pairs](results/m4-fused-bytes.csv). All measurements here are
single-state latency. Frequencies and core placement were uncontrolled.

## Earlier VEX.128 on Intel Xeon 6975P-C

On the [first native comparison run](https://github.com/moritayasuaki/areion/actions/runs/49208006217/job/151380849508)
on 2026-12-14, the tuner selected VEX.128 for Areion-256 forward only.
All ten pairs favored VEX.128 there. The other median ratios were within
0.3% of parity, despite large reductions in instruction count. This was a
shared Ubuntu 24.04 runner with GCC 13.3.0.

| Operation | VEX.128 ns | AES-NI ns | AES-NI / VEX.128 | VEX.128 wins |
| --- | ---: | ---: | ---: | ---: |
| 256 forward | 17.53 | 18.04 | 1.028× | 10/10 |
| 512 forward | 18.65 | 18.62 | 0.997× | 3/10 |
| 256 inverse | 25.22 | 25.23 | 1.000× | 5/10 |
| 512 inverse | 42.75 | 42.79 | 1.001× | 8/10 |

[Profile pairs](results/xeon-6975pc-vex-profiles.csv). In separate paired
runs against GMO, the [direct API](results/xeon-6975pc-vex-words.csv) was
about 1.9% faster on 512 forward. The other direct results were within
0.2% of parity. VEX.128 beat the [byte API](results/xeon-6975pc-vex-bytes.csv)
in every pair, with median ratios from 1.07× to 1.19×. Both GMO comparisons
timed the full VEX profile.

## Earlier VEX.128 on AMD EPYC 7763

The [AMD comparison job](https://github.com/moritayasuaki/areion/actions/runs/49208171798/job/151381375620)
ran on 2026-12-14 using the same CPU assembly as the Xeon test. All four
paired medians were within 0.2% of parity. The tuner kept the original
AES-NI schedule for all four routines on this shared Ubuntu 24.04 runner
with GCC 13.3.0.

| Operation | VEX.128 ns | AES-NI ns | AES-NI / VEX.128 | VEX.128 wins |
| --- | ---: | ---: | ---: | ---: |
| 256 forward | 27.70 | 27.70 | 0.999× | 4/10 |
| 512 forward | 26.23 | 26.17 | 0.998× | 3/10 |
| 256 inverse | 40.15 | 40.21 | 1.001× | 7/10 |
| 512 inverse | 58.84 | 58.86 | 1.000× | 5/10 |

[Profile pairs](results/epyc-7763-vex-profiles.csv). The full VEX profile
also ran within 0.3% of [GMO's direct API](results/epyc-7763-vex-words.csv)
and won every pair against the [byte API](results/epyc-7763-vex-bytes.csv).
The two x86 hosts illustrate why the tuner measures the local machine.
Neither result is a general recommendation for a vendor or processor family.

## CPU generation checks

Use `make tune` for host selection or `make ARCH=x86_vex compare-profiles`
for a direct comparison on a compatible x86-64 machine. The
[selector](tune.py) checks alternating sample order and recomputes the
median speedup from the integer timings. It copies whole generated routines
sharing an identical constant pool. The resulting archive must pass the
native vector, overlap and guard tests.

QEMU functional checks exercised VEX.128 on Sandy Bridge with AES enabled
and AVX2 and VAES disabled, Ivy Bridge, Haswell, Broadwell, Skylake Client,
Ice Lake Server, Sapphire Rapids, EPYC, Rome and Milan models. The legacy
schedule ran on Westmere. RISC-V was tested at VLEN 128, 256 and 512.
CI repeats a subset of the x86 checks, runs both Arm schedules on Cortex-A53,
Cortex-A72 and Neoverse N1 models, and tests all three RISC-V lengths.
Emulation supplies functional checks only.

| Linked instructions through return | 256 | 256 inverse | 512 | 512 inverse |
| --- | ---: | ---: | ---: | ---: |
| AES-NI | 66 | 66 | 160 | 175 |
| Earlier VEX.128 | 36 | 36 | 85 | 100 |
| Updated VEX.128 | 36 | 36 | 85 | 74 |
| Original RV64 | 93 | 93 | 201 | 231 |
| Updated RV64 | 82 | 82 | 185 | 215 |

The revised VEX.128 inverse uses 64 AES instructions, down from 90.
See the [updated single-state and batch comparisons](WIDE.md).
Counts exclude alignment and data. A lower instruction count alone
does not predict latency on a given microarchitecture.

## Earlier Apple M4 baseline

GMO's direct vector functions won all 20 forward pairs. The assembly won
19 of 20 inverse pairs. These results describe single-state latency on
this host. They do not measure parallel throughput or cryptographic security.

| Operation | Assembly ns | GMO ns | GMO / assembly | Assembly wins |
| --- | ---: | ---: | ---: | ---: |
| 256 forward | 23.11 | 19.49 | 0.85× | 0/10 |
| 512 forward | 26.87 | 21.30 | 0.80× | 0/10 |
| 256 inverse | 16.43 | 18.75 | 1.14× | 10/10 |
| 512 inverse | 28.33 | 29.90 | 1.06× | 9/10 |

[Raw samples for the direct vector API](results/m4-words.csv).
This comparison uses the aligned `*_256_ref` and `*_512_ref` functions.
The second comparison uses the byte API, which includes the reference's
load, dispatch and store wrapper. These are separate paired runs.

| Operation | Assembly ns | GMO byte API ns | GMO / assembly | Assembly wins |
| --- | ---: | ---: | ---: | ---: |
| 256 forward | 23.19 | 22.68 | 0.97× | 1/10 |
| 512 forward | 26.51 | 24.63 | 0.93× | 0/10 |
| 256 inverse | 16.27 | 23.53 | 1.45× | 10/10 |
| 512 inverse | 28.21 | 33.42 | 1.19× | 10/10 |

[Raw samples for the byte API](results/m4-bytes.csv).
Measured on 2026-12-14, Apple M4, macOS 27.2.1, Apple Clang 21.0.0,
[assembly revision ca1f361](https://github.com/moritayasuaki/areion/tree/ca1f361ce45c73a1156df59332f00be91cdf191e/asm).
The C reference uses hardware AES intrinsics. Each source file is compiled
separately with `-O3 -march=armv8-a+crypto` on Arm and `-O3 -march=native
-mtune=native` on x86-64. Both implementations use the same caller, buffer
alignment and monotonic clock. No core pinning or frequency locking was used.

## Earlier Intel Xeon Platinum 8573C baseline

On the [Ubuntu x86-64 runner](https://github.com/moritayasuaki/areion/actions/runs/49199810600/job/151354472862)
the direct API took roughly 2–3% less time on forward calls. The paired
inverse ratios were within 0.2% of 1, and the faster implementation varied
between samples. The assembly won every pair against the byte wrapper.

| Operation | Assembly ns | GMO direct ns | GMO / assembly | Assembly wins |
| --- | ---: | ---: | ---: | ---: |
| 256 forward | 19.43 | 18.89 | 0.972× | 0/10 |
| 512 forward | 20.12 | 19.73 | 0.982× | 1/10 |
| 256 inverse | 27.19 | 27.19 | 0.999× | 5/10 |
| 512 inverse | 46.13 | 46.17 | 0.998× | 4/10 |

| Operation | Assembly ns | GMO byte API ns | GMO / assembly | Assembly wins |
| --- | ---: | ---: | ---: | ---: |
| 256 forward | 19.45 | 22.30 | 1.145× | 10/10 |
| 512 forward | 20.05 | 23.61 | 1.178× | 10/10 |
| 256 inverse | 27.21 | 30.57 | 1.124× | 10/10 |
| 512 inverse | 46.10 | 49.49 | 1.073× | 10/10 |

[Direct samples](results/xeon-8573c-words.csv) and
[byte API samples](results/xeon-8573c-bytes.csv) from the first successful
comparison job, 2026-12-14. The runner used Ubuntu 24.04 and GCC 13.3.0.
Its CPU model and load can change between runs. Compare the two
implementations within each pair, keeping the host and entry point fixed.

## How the comparison works

1. The [native probe](compare.c) compares each operation against the selected baseline on
   1,024 deterministic inputs before each timing pair. It also compares the
   final in-place states after the two timed chains. Any mismatch fails the run.
2. Each side starts at zero in a 64-byte-aligned buffer, warms up for 4,096
   calls and times 1,000,000 dependent in-place calls. Compilation, process
   startup and differential checks are outside the timed interval.
3. [Risp](compare.risp) starts a fresh probe for each pair and alternates
   assembly first (`ab`) with reference first (`ba`). It keeps all ten
   pairs for each operation and computes the median of each time and of
   the paired ratios. A ratio over 1 favors assembly. The median of paired
   ratios can differ from the ratio of medians.
4. See `build/<arch>/compare-words.csv` and `build/<arch>/compare-bytes.csv`.
   The raw times are nanoseconds for a batch. The last three columns show
   time per call and the paired ratio. CI archives the x86-64 samples for
   each run. Shared runner timings are descriptive and have no pass threshold.
