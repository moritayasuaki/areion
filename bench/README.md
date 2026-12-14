# Areion CPU comparison

Run `make compare` on an Arm64 AES or x86-64 AES-NI host with Git, a C11
compiler and [Risp](https://github.com/moritayasuaki/risp). The first run
fetches [GMO Cybersecurity by Ierae's C reference](https://github.com/gmo-ierae/low-latency-crypto-areion/tree/acb39e182c1af215f2421ca2f88f5e8cf9ddcf13)
into the ignored `build/gmo` directory. The build checks the revision and
requires a clean checkout. The standard `make verify` works offline with
its usual prerequisites.

## Apple M4 results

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

## How the comparison works

1. The [native probe](compare.c) compares each operation against GMO on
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
