#include "areion.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*permutation)(uint8_t *, const uint8_t *);

/* https://www.ietf.org/archive/id/draft-sakemi-areion-01.html#appendix-B
 * B.1 and B.2 each give the outputs for all-zero and counting inputs. */
static const uint8_t vectors256[2][32] = {
    {
        0x28, 0x12, 0xa7, 0x24, 0x65, 0xb2, 0x6e, 0x9f,
        0xca, 0x75, 0x83, 0xf6, 0xe4, 0x12, 0x3a, 0xa1,
        0x49, 0x0e, 0x35, 0xe7, 0xd5, 0x20, 0x3e, 0x4b,
        0xa2, 0xe9, 0x27, 0xb0, 0x48, 0x2f, 0x4d, 0xb8,
    },
    {
        0x68, 0x84, 0x5f, 0x13, 0x2e, 0xe4, 0x61, 0x60,
        0x66, 0xc7, 0x02, 0xd9, 0x42, 0xa3, 0xb2, 0xc3,
        0xa3, 0x77, 0xf6, 0x5b, 0x13, 0xbb, 0x05, 0xc7,
        0xcd, 0x1f, 0xb2, 0x9c, 0x89, 0xaf, 0xa1, 0x85,
    },
};

static const uint8_t vectors512[2][64] = {
    {
        0xb2, 0xad, 0xb0, 0x4f, 0xa9, 0x1f, 0x90, 0x15,
        0x59, 0x36, 0x71, 0x22, 0xcb, 0x3c, 0x96, 0xa9,
        0x78, 0xcf, 0x3e, 0xe4, 0xb7, 0x3c, 0x6a, 0x54,
        0x3f, 0xe6, 0xdc, 0x85, 0x77, 0x91, 0x02, 0xe7,
        0xe3, 0xf5, 0x50, 0x10, 0x16, 0xce, 0xed, 0x1d,
        0xd2, 0xc4, 0x8d, 0x0b, 0xc2, 0x12, 0xfb, 0x07,
        0xad, 0x16, 0x87, 0x94, 0xbd, 0x96, 0xcf, 0xf3,
        0x59, 0x09, 0xcd, 0xd8, 0xe2, 0x27, 0x49, 0x28,
    },
    {
        0xb6, 0x90, 0xb8, 0x82, 0x97, 0xec, 0x47, 0x0b,
        0x07, 0xdd, 0xa9, 0x2b, 0x91, 0x95, 0x9c, 0xff,
        0x13, 0x5e, 0x9a, 0xc5, 0xfc, 0x3d, 0xc9, 0xb6,
        0x47, 0xa4, 0x3f, 0x4d, 0xaa, 0x8d, 0xa7, 0xa4,
        0xe0, 0xaf, 0xbd, 0xd8, 0xe6, 0xe2, 0x55, 0xc2,
        0x45, 0x27, 0x73, 0x6b, 0x29, 0x8b, 0xd6, 0x1d,
        0xe4, 0x60, 0xba, 0xb9, 0xea, 0x79, 0x15, 0xc6,
        0xd6, 0xdd, 0xbe, 0x05, 0xfe, 0x8d, 0xde, 0x40,
    },
};

static void check_layouts(permutation fn, const char *name, int vector, int n,
                          const uint8_t *input, const uint8_t *output)
{
    /* Unaligned source. Sweep every overlap in both directions, including
     * in-place, and leave room for disjoint buffers with guards. */
    enum { source = 97, capacity = 256 };
    _Alignas(16) uint8_t actual[capacity];
    uint8_t expected[capacity];
    for (int delta = -n - 16; delta <= n + 16; ++delta) {
        memset(actual, 0xa5, sizeof actual);
        memcpy(actual + source, input, n);
        memcpy(expected, actual, sizeof actual);
        memcpy(expected + source + delta, output, n);
        fn(actual + source + delta, actual + source);
        if (memcmp(actual, expected, sizeof actual) != 0) {
            fprintf(stderr, "Areion-%d %s vector %d failed at offset %+d\n",
                    n * 8, name, vector, delta);
            exit(EXIT_FAILURE);
        }
    }
}

static void check_width(int n, permutation forward, permutation inverse,
                        const uint8_t *zero, const uint8_t *counting)
{
    uint8_t input[64] = {0}, tmp[64], result[64];
    check_layouts(forward, "forward", 1, n, input, zero);
    check_layouts(inverse, "inverse", 1, n, zero, input);
    for (int i = 0; i < n; ++i)
        input[i] = (uint8_t)i;
    check_layouts(forward, "forward", 2, n, input, counting);
    check_layouts(inverse, "inverse", 2, n, counting, input);

    uint32_t state = 0x31415926;
    for (int trial = 0; trial < 1024; ++trial) {
        for (int i = 0; i < n; ++i) {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            input[i] = (uint8_t)state;
        }
        forward(tmp, input);
        inverse(result, tmp);
        if (memcmp(input, result, n) != 0) {
            fprintf(stderr, "Areion-%d inverse(forward(x)) failed at trial %d\n", n * 8, trial);
            exit(EXIT_FAILURE);
        }
        inverse(tmp, input);
        forward(result, tmp);
        if (memcmp(input, result, n) != 0) {
            fprintf(stderr, "Areion-%d forward(inverse(x)) failed at trial %d\n", n * 8, trial);
            exit(EXIT_FAILURE);
        }
    }
}

int main(void)
{
    check_width(32, areion256, areion256_inverse, vectors256[0], vectors256[1]);
    check_width(64, areion512, areion512_inverse, vectors512[0], vectors512[1]);
    puts("Areion-256 and Areion-512 vectors, buffer layouts and round trips passed.");
    return EXIT_SUCCESS;
}
