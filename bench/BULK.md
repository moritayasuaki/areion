# Bulk calls and language runtimes

**Use a bulk call when independent inputs are available.** With Areion-256
forward on the M4, Go took 24.64 ns per state with one state per call and
2.18 ns with 256. Batching combines instruction-level parallelism with fewer
cross-language calls. If the next input depends on the previous result,
the single-state measurements are more relevant.

See the [caller guide](env/README.md) for the build commands and protocol.
Run from the repository root on a supported processor.

```sh
make tune-wide
make ARCH=tuned WIDE=tuned bench-env
make ARCH=tuned WIDE=tuned bench-bulk
make ARCH=tuned WIDE=tuned ENV_PYTHON=1 bench-env ENV_ARGS="--samples 8 --output build/python.csv"
```

## C, Rust and Go

Each number is the median **ns per state** for the forward permutation.
All callers run the same assembly on the same input. Each sample processes
524,288 states in place. Caller order rotates over nine samples. Startup,
allocation and formatting are outside the timer. Each CSV includes
both directions, all samples, tool versions, median ns per call, MB/s
and a digest of the verified output. Digests agree across processors
and languages for all twelve combinations of operation and batch.

| CPU | States per call | 256 C | 256 Rust | 256 Go | 512 C | 512 Rust | 512 Go |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [Apple M4](results/env-m4.csv) | 1 | 19.106 | 19.114 | 24.640 | 22.373 | 22.420 | 25.061 |
| [Apple M4](results/env-m4.csv) | 8 | 3.057 | 3.035 | 4.421 | 5.163 | 5.155 | 7.145 |
| [Apple M4](results/env-m4.csv) | 256 | 2.083 | 2.069 | 2.183 | 5.219 | 5.189 | 5.276 |
| [Xeon 8370C](results/env-xeon8370c.csv) | 1 | 20.495 | 20.147 | 42.228 | 25.602 | 25.525 | 47.844 |
| [Xeon 8370C](results/env-xeon8370c.csv) | 8 | 3.239 | 3.115 | 7.037 | 6.237 | 6.072 | 11.177 |
| [Xeon 8370C](results/env-xeon8370c.csv) | 256 | 2.715 | 2.649 | 2.678 | 5.821 | 5.924 | 6.533 |
| [Xeon 6975P-C](results/env-xeon6975pc.csv) | 1 | 17.645 | 17.628 | 26.111 | 18.664 | 18.607 | 29.907 |
| [Xeon 6975P-C](results/env-xeon6975pc.csv) | 8 | 2.605 | 2.498 | 4.119 | 5.238 | 5.334 | 8.374 |
| [Xeon 6975P-C](results/env-xeon6975pc.csv) | 256 | 2.035 | 2.024 | 2.134 | 5.130 | 5.048 | 5.255 |
| [EPYC 7763](results/env-epyc7763.csv) | 1 | 27.851 | 27.828 | 42.110 | 26.359 | 26.371 | 44.468 |
| [EPYC 7763](results/env-epyc7763.csv) | 8 | 4.117 | 4.093 | 6.652 | 6.973 | 6.956 | 11.943 |
| [EPYC 7763](results/env-epyc7763.csv) | 256 | 3.546 | 3.552 | 3.699 | 6.967 | 6.927 | 7.520 |
| [EPYC 9V74](results/env-epyc9v74.csv) | 1 | 24.410 | 24.383 | 39.370 | 23.069 | 23.026 | 40.637 |
| [EPYC 9V74](results/env-epyc9v74.csv) | 8 | 3.329 | 3.320 | 6.220 | 5.743 | 5.769 | 9.727 |
| [EPYC 9V74](results/env-epyc9v74.csv) | 256 | 2.733 | 2.730 | 2.958 | 5.557 | 5.547 | 5.753 |

In a separate [eight-sample M4 run including Python](results/env-m4-python.csv),
Python 3.15 via ctypes took 161.62, 26.63 and 2.88 ns per Areion-256 state
at batches of 1, 8 and 256. The corresponding C medians in that run were
18.22, 3.03 and 2.07 ns. These timings include the cost of the Python loop
and the foreign call. They do not predict application performance when
allocation, data conversion or I/O dominates.

## Holding the workload fixed

All columns use the same C caller and 256 independent states per round.
The controls use 256 standalone scalar calls or 32 standalone x8 calls.
The bulk column uses a single assembly call. Values are median ns per
state over nine samples. The speedup divides the scalar median by the bulk
median. These independent samples are separate from the paired Risp trials.

| CPU | Operation | Scalar loop | x8 loop | Bulk | vs scalar |
| --- | --- | ---: | ---: | ---: | ---: |
| [Apple M4](results/bulk-m4.csv) | 256 forward | 2.615 | 1.923 | 2.016 | 1.30× |
| [Apple M4](results/bulk-m4.csv) | 256 inverse | 3.523 | 2.468 | 2.493 | 1.41× |
| [Apple M4](results/bulk-m4.csv) | 512 forward | 6.197 | 5.074 | 5.054 | 1.23× |
| [Apple M4](results/bulk-m4.csv) | 512 inverse | 12.194 | 8.930 | 8.917 | 1.37× |
| [Xeon 6975P-C](results/bulk-xeon6975pc.csv) | 256 forward | 4.321 | 2.039 | 2.027 | 2.13× |
| [Xeon 6975P-C](results/bulk-xeon6975pc.csv) | 256 inverse | 4.970 | 2.126 | 2.123 | 2.34× |
| [Xeon 6975P-C](results/bulk-xeon6975pc.csv) | 512 forward | 11.061 | 5.205 | 5.083 | 2.18× |
| [Xeon 6975P-C](results/bulk-xeon6975pc.csv) | 512 inverse | 9.981 | 4.422 | 4.328 | 2.31× |
| [EPYC 7763](results/bulk-epyc7763.csv) | 256 forward | 7.016 | 3.548 | 3.527 | 1.99× |
| [EPYC 7763](results/bulk-epyc7763.csv) | 256 inverse | 9.576 | 4.249 | 4.300 | 2.23× |
| [EPYC 7763](results/bulk-epyc7763.csv) | 512 forward | 14.351 | 6.927 | 6.963 | 2.06× |
| [EPYC 7763](results/bulk-epyc7763.csv) | 512 inverse | 17.540 | 6.744 | 6.722 | 2.61× |
| [EPYC 9V74](results/bulk-epyc9v74.csv) | 256 forward | 5.887 | 2.743 | 2.744 | 2.15× |
| [EPYC 9V74](results/bulk-epyc9v74.csv) | 256 inverse | 8.119 | 3.691 | 3.686 | 2.20× |
| [EPYC 9V74](results/bulk-epyc9v74.csv) | 512 forward | 12.515 | 5.552 | 5.538 | 2.26× |
| [EPYC 9V74](results/bulk-epyc9v74.csv) | 512 inverse | 15.152 | 5.203 | 5.196 | 2.92× |

The M4 x8 loop was about 5% faster than the bulk entry for 256 forward.
For a C application already using x8, measure before switching. The bulk
entry also handles arbitrary counts and reduces the work done by the caller.

## Paired comparisons with GMO

`make compare-wide` checks the assembly against the
[pinned GMO direct vector API](https://github.com/gmo-ierae/low-latency-crypto-areion/tree/acb39e182c1af215f2421ca2f88f5e8cf9ddcf13).
The candidate processes eight states and the reference makes eight
independent calls. Risp alternates execution order for ten pairs of
one million states per operation. Each entry below is the median of
the ten reference-time / assembly-time ratios. The x86 CSVs also give
results for every other compatible profile against GMO, the original
AES-NI routines and the tuned scalar routines.

| CPU | x8 schedule | 256 | 256 inverse | 512 | 512 inverse |
| --- | --- | ---: | ---: | ---: | ---: |
| [Apple M4](results/x8-m4-gmo.csv) | Arm AES | 1.83× | 1.66× | 1.20× | 1.24× |
| [Xeon 8370C](results/bulk-x8-xeon8370c.csv) | VAES-256 | 1.74× | 1.66× | 2.21× | 5.16× |
| [Xeon 6975P-C](results/bulk-x8-xeon6975pc.csv) | VAES-256 | 1.68× | 1.48× | 1.93× | 4.15× |
| [EPYC 7763](results/bulk-x8-epyc7763.csv) | VAES-256 | 1.62× | 1.68× | 2.03× | 4.05× |
| [EPYC 9V74](results/bulk-x8-epyc9v74.csv) | VAES-256 | 1.74× | 1.72× | 2.12× | 4.41× |

The M4 used the fused forward and original inverse scalar routines.
[Raw M4 comparisons with tuned scalar](results/x8-m4-scalar.csv) give
1.21–1.83×. All four x86 hosts picked VAES-256 for every x8 operation.
The EPYC 7763 lacked AVX-512F. The three hosts with AVX-512F also ran
the VAES-512 benchmarks. Both AMD hosts used AES-NI for the scalar
functions except 512 inverse, which used VEX.128. Both Intel hosts
used VEX.128 for 256 forward and 512 inverse. The 8370C also used
VEX.128 for the other two operations. The 6975P-C retained AES-NI for those.

## WebAssembly and GPU work

The SIMD module now uses in-register byte swizzles for finite-field
arithmetic. On Apple M4 with Node.js 22.23.5, the
[paired comparison](results/wasm-m4.csv) against
[`4ebeb40`](https://github.com/moritayasuaki/areion/tree/4ebeb40) gave
the following results. Each side ran 4,096 warmup calls and 16,384 timed
dependent calls per sample. Each function won all ten pairs. The comparison
checks 2,048 deterministic cases per function before timing.

| Operation | Previous ns | New ns | Paired speedup |
| --- | ---: | ---: | ---: |
| 256 forward | 4625.20 | 362.67 | 12.76× |
| 256 inverse | 4500.56 | 369.92 | 12.17× |
| 512 forward | 10134.55 | 781.12 | 13.01× |
| 512 inverse | 9838.51 | 901.84 | 10.91× |

```sh
make test-wasm
git show 4ebeb40:wasm/areion.wat > build/previous.wat
wat2wasm build/previous.wat -o build/previous.wasm
node wasm/compare.mjs build/previous.wasm build/areion.wasm
```

The [GPU report](../gpu/README.md#round-schedule) counts instructions
in the new AMD and NVIDIA round schedules. Both AMD architectures and
seven NVIDIA targets assembled. The GPU code uses data-dependent
table addresses and requires public inputs. No physical GPU or RISC-V
timings were collected. Emulated tests check correctness only.

## Provenance and limits

The table links point to raw CSVs. These are snapshots from December 15,
2026. Host load, compiler versions, clock frequency and thermal limits
can affect the results. GitHub-hosted runners are shared. The tuner
chooses schedules using eight states, which may differ from the best
choice for a larger buffer.

* Apple M4 on macOS with Apple Clang 21. The Python comparison uses
  the same tuned schedules as the C, Rust and Go run.
* [Xeon Platinum 8370C, Ubuntu 24.04](https://github.com/moritayasuaki/areion/actions/runs/49496636905/job/152376209563)
  and [Xeon 6975P-C, Ubuntu latest](https://github.com/moritayasuaki/areion/actions/runs/49496636905/job/152376209288)
  for the language and Risp comparisons.
* [Xeon 6975P-C, Ubuntu latest](https://github.com/moritayasuaki/areion/actions/runs/49497914147/job/152380633378)
  for the equal-work C comparison with the same selected schedules.
* [AMD EPYC 7763, Ubuntu 24.04](https://github.com/moritayasuaki/areion/actions/runs/49498433529/job/152382401768)
  and [AMD EPYC 9V74, Ubuntu latest](https://github.com/moritayasuaki/areion/actions/runs/49498433529/job/152382401698)
  for the language, equal-work C and Risp comparisons.
* The [earlier EPYC and Xeon report](WIDE.md) covers a previous revision.
  The updated x86 code also passed scalar QEMU tests on EPYC, Rome and
  Milan and x8 and bulk tests on the emulated Milan profile with VAES.
