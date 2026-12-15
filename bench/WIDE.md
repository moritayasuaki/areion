# Areion on Intel and AMD

These runs predate the bulk API. See the [new comparisons](BULK.md)
for the revised x8 schedules and caller measurements.

**The tuner selected 256-bit VAES for 15 of 16 processor and operation
combinations.** For Areion-512 forward on AMD EPYC 9V45, 512-bit VAES
won with 3.58 ns per state, compared with 9.91 ns for AES-NI and 4.59 ns
for 256-bit VAES. The EPYC 7763 runner lacked AVX-512F. These are
single-threaded measurements on shared machines.

The [first runs](https://github.com/moritayasuaki/areion/tree/ff6e1495431839b4425fb541785bcf267b92d5ec)
on 2026-12-14 covered the Xeon 6975P-C and EPYC 7763. The
[second runs](https://github.com/moritayasuaki/areion/tree/d583cfdaa46544bcc6097e92578074c90dbd5466)
on 2026-12-15 covered the Xeon Platinum 8573C and EPYC 9V45. Both
revisions used identical assembly, probes and tuning algorithms.
The AES-NI baseline is the existing
[unmodified assembly](../asm/x86_64.S). The two other baselines are the
current host-tuned single-state functions and the aligned direct vector API of
[GMO's pinned reference](https://github.com/gmo-ierae/low-latency-crypto-areion/tree/acb39e182c1af215f2421ca2f88f5e8cf9ddcf13).

## Single-state latency

Each result comes from one dependent chain of calls. For Areion-512
inverse, VEX.128 now carries two transformed words across round boundaries.
Linearity of MixColumns lets AESDEC compute the next transformed word
directly. This cuts the number of AES instructions from 90 to 64.
The other three single-state schedules are unchanged.

| Host | Operation | AES-NI ns | VEX.128 ns | AES-NI / VEX.128 |
| --- | --- | ---: | ---: | ---: |
| Xeon 6975P-C | 256 forward | 17.97 | 17.49 | 1.029× |
| Xeon 6975P-C | 512 forward | 18.53 | 18.55 | 0.999× |
| Xeon 6975P-C | 256 inverse | 25.09 | 25.12 | 0.999× |
| Xeon 6975P-C | 512 inverse | 42.59 | 26.31 | 1.618× |
| EPYC 7763 | 256 forward | 27.71 | 27.72 | 1.000× |
| EPYC 7763 | 512 forward | 26.20 | 26.16 | 1.001× |
| EPYC 7763 | 256 inverse | 40.14 | 40.17 | 0.999× |
| EPYC 7763 | 512 inverse | 58.83 | 41.39 | 1.421× |
| Xeon 8573C | 256 forward | 22.67 | 22.12 | 1.027× |
| Xeon 8573C | 512 forward | 23.37 | 23.38 | 0.999× |
| Xeon 8573C | 256 inverse | 31.72 | 31.70 | 1.000× |
| Xeon 8573C | 512 inverse | 53.69 | 33.20 | 1.618× |
| EPYC 9V45 | 256 forward | 19.89 | 20.23 | 0.990× |
| EPYC 9V45 | 512 forward | 19.48 | 19.39 | 0.994× |
| EPYC 9V45 | 256 inverse | 28.72 | 28.71 | 1.000× |
| EPYC 9V45 | 512 inverse | 43.01 | 30.54 | 1.417× |

The scalar tuner chose VEX.128 for 512 inverse on all four hosts and 256
forward on both Xeons. It kept AES-NI for the remaining functions.

## Eight-state throughput

Each x8 call operates on eight independent, contiguous states. Each
baseline calls its regular function eight times on those same states.
The x8 and AES-NI times are median **nanoseconds per state** from their
paired run, including packing, return and stores. Each speedup column
comes from a separate paired run against the named baseline. A ratio of
2× means twice as many states per second. All three baseline comparisons
include the full call overhead of the corresponding API.

### Intel Xeon 6975P-C

[Ubuntu 24.04, GCC 13.3.0](https://github.com/moritayasuaki/areion/actions/runs/49270335935/job/151586666591)
· [Raw measurements](results/x8-xeon6975pc.csv)

| x8 kernel | Operation | x8 ns | AES-NI ns | vs AES-NI | vs tuned | vs GMO |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| AVX2 | 256 forward | 4.05 | 4.46 | 1.101× | 1.047× | 1.058× |
| AVX2 | 512 forward | 9.73 | 10.79 | 1.108× | 1.097× | 1.056× |
| AVX2 | 256 inverse | 4.36 | 4.76 | 1.092× | 1.081× | 1.108× |
| AVX2 | 512 inverse | 8.63 | 19.61 | 2.274× | 1.160× | 2.233× |
| VAES 256 | 256 forward | 2.67 | 4.56 | 1.710× | 1.585× | 1.603× |
| VAES 256 | 512 forward | 5.32 | 10.70 | 2.009× | 1.995× | 1.929× |
| VAES 256 | 256 inverse | 3.34 | 4.77 | 1.428× | 1.425× | 1.440× |
| VAES 256 | 512 inverse | 4.66 | 19.64 | 4.216× | 2.148× | 4.149× |
| VAES 512 | 256 forward | 2.78 | 4.45 | 1.598× | 1.522× | 1.535× |
| VAES 512 | 512 forward | 5.70 | 10.67 | 1.870× | 1.858× | 1.800× |
| VAES 512 | 256 inverse | 3.53 | 4.72 | 1.333× | 1.343× | 1.359× |
| VAES 512 | 512 inverse | 5.09 | 19.63 | 3.857× | 1.964× | 3.786× |

### AMD EPYC 7763

[Ubuntu 26.04, GCC 15.2.0](https://github.com/moritayasuaki/areion/actions/runs/49270335935/job/151586666872)
· [Raw measurements](results/x8-epyc7763.csv)

| x8 kernel | Operation | x8 ns | AES-NI ns | vs AES-NI | vs tuned | vs GMO |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| AVX2 | 256 forward | 5.98 | 6.92 | 1.154× | 1.164× | 1.110× |
| AVX2 | 512 forward | 12.40 | 14.15 | 1.142× | 1.144× | 1.132× |
| AVX2 | 256 inverse | 7.13 | 9.41 | 1.320× | 1.316× | 1.277× |
| AVX2 | 512 inverse | 11.89 | 27.64 | 2.322× | 1.466× | 2.310× |
| VAES 256 | 256 forward | 4.07 | 6.93 | 1.700× | 1.701× | 1.610× |
| VAES 256 | 512 forward | 6.91 | 14.17 | 2.051× | 2.053× | 2.027× |
| VAES 256 | 256 inverse | 5.43 | 9.44 | 1.737× | 1.738× | 1.676× |
| VAES 256 | 512 inverse | 6.79 | 27.60 | 4.062× | 2.567× | 4.048× |

### Intel Xeon Platinum 8573C

[Ubuntu 24.04, GCC 13.3.0](https://github.com/moritayasuaki/areion/actions/runs/49476800711/job/152310257109)
· [Raw measurements](results/x8-xeon8573c.csv)

| x8 kernel | Operation | x8 ns | AES-NI ns | vs AES-NI | vs tuned | vs GMO |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| AVX2 | 256 forward | 5.10 | 5.82 | 1.137× | 1.045× | 1.053× |
| AVX2 | 512 forward | 12.26 | 13.55 | 1.104× | 1.103× | 1.043× |
| AVX2 | 256 inverse | 5.49 | 5.99 | 1.090× | 1.097× | 1.102× |
| AVX2 | 512 inverse | 10.93 | 24.74 | 2.265× | 1.151× | 2.181× |
| VAES 256 | 256 forward | 3.37 | 5.84 | 1.735× | 1.607× | 1.604× |
| VAES 256 | 512 forward | 6.44 | 13.56 | 2.104× | 2.106× | 1.983× |
| VAES 256 | 256 inverse | 4.23 | 6.04 | 1.426× | 1.455× | 1.436× |
| VAES 256 | 512 inverse | 5.87 | 24.74 | 4.220× | 2.142× | 4.066× |
| VAES 512 | 256 forward | 3.52 | 5.80 | 1.649× | 1.515× | 1.506× |
| VAES 512 | 512 forward | 7.21 | 13.55 | 1.878× | 1.879× | 1.770× |
| VAES 512 | 256 inverse | 4.46 | 6.05 | 1.354× | 1.366× | 1.351× |
| VAES 512 | 512 inverse | 6.49 | 24.73 | 3.830× | 1.916× | 3.672× |

### AMD EPYC 9V45

[Ubuntu 26.04, GCC 15.2.0](https://github.com/moritayasuaki/areion/actions/runs/49476800711/job/152310256972)
· [Raw measurements](results/x8-epyc9v45.csv)

| x8 kernel | Operation | x8 ns | AES-NI ns | vs AES-NI | vs tuned | vs GMO |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| AVX2 | 256 forward | 3.99 | 4.46 | 1.118× | 1.116× | 1.086× |
| AVX2 | 512 forward | 8.39 | 9.93 | 1.184× | 1.189× | 1.145× |
| AVX2 | 256 inverse | 4.60 | 6.03 | 1.299× | 1.306× | 1.274× |
| AVX2 | 512 inverse | 7.64 | 18.97 | 2.497× | 1.419× | 2.432× |
| VAES 256 | 256 forward | 2.73 | 4.40 | 1.608× | 1.617× | 1.549× |
| VAES 256 | 512 forward | 4.59 | 9.89 | 2.158× | 2.153× | 2.084× |
| VAES 256 | 256 inverse | 3.75 | 5.93 | 1.585× | 1.590× | 1.555× |
| VAES 256 | 512 inverse | 4.58 | 18.94 | 4.146× | 2.380× | 4.066× |
| VAES 512 | 256 forward | 3.01 | 4.44 | 1.475× | 1.477× | 1.414× |
| VAES 512 | 512 forward | 3.58 | 9.91 | 2.766× | 2.771× | 2.679× |
| VAES 512 | 256 inverse | 4.15 | 5.96 | 1.437× | 1.437× | 1.405× |
| VAES 512 | 512 inverse | 4.81 | 19.26 | 4.041× | 2.318× | 3.931× |

## Reproduction and interpretation

Use the [Risp installation steps](../README.md#measure-performance) and a
native x86-64 host with AES-NI and AVX2. Run the following from the root.

```sh
make test-wide
make compare-wide
```

* The [CPU probe](x86-profile.c) checks CPUID and enabled OS vector state.
  The [generator](../EmitWide.lean) interleaves four independent XMM
  chains for AVX2. The YMM and ZMM schedules process two and four states
  per instruction respectively. In each case the result is exactly eight
  independent permutations. See the [Intel AES instruction reference](https://cdrdv2-public.intel.com/843829/325383-sdm-vol-2abcd-dec-24.pdf#page=166).
* The [native check](../tests/wide.c) covers all alignments modulo 64,
  guard pages, read-only inputs, disjoint and in-place calls, canaries and
  round trips. The [Lean model](../Areion/Wide.lean) covers lane arithmetic,
  grouping, offsets and ZMM shuffles. It trusts the emitter and assembler.
* The [probe](compare.c) compares 1,024 deterministic inputs before timing
  each pair and verifies all eight final states. After warming up with
  4,096 states per side it times 125,000 in-place batches with eight
  independent chains, one million states per side. A single-state test
  instead uses one million dependent calls. The scalar driver uses
  indirect calls and an aligned buffer on both sides.
* [Risp](compare.risp) alternates order across ten pairs, spawning a new
  process each time. The reported speedup is the median of the ten
  baseline/candidate ratios. Shared CI runners used their normal clocks
  and scheduling. Do not compare absolute times across hosts as a CPU
  ranking.
* [Batch selection](tune_wide.py) ranks compatible kernels by paired
  throughput relative to the tuned single-state baseline, separately for
  each operation. It prefers the narrower kernel when it is within 2% of
  the best ratio. It tests the combined archive again. Selection changes
  only the x8 library. It never routes an individual call through a batch.
* In the raw files, `profile=x86_vex` denotes a single-state measurement.
  For x8 rows, `calls` counts states. The columns `asm_ns` and `baseline_ns`
  are total elapsed nanoseconds. The profile and baseline columns identify
  the pair. The committed files combine the Risp rows from
  `build/x86_*/compare-x8*.csv`, `build/x86_vex/compare-profiles.csv`
  and `build/x86_vex/compare-words.csv`.

The YMM loader reads the final 16 bytes explicitly to work around
[an older QEMU memory-width issue](https://qemu.googlesource.com/qemu/+/feea87cd6b645d5166bdd304aac88f47f63dc2ef).
All times above were measured on native runners.
