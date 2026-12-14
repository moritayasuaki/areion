/* Differential tests for eight independent contiguous states. */
#define _DEFAULT_SOURCE 1
#define _DARWIN_C_SOURCE 1
#include "areion.h"
#include "areion_x8.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

typedef void (*permutation)(uint8_t *, const uint8_t *);
struct operation {
    const char *name;
    size_t width;
    permutation scalar, batch, undo;
};

static const struct operation ops[] = {
    {"areion256_x8", 32, areion256, areion256_x8, areion256_inverse_x8},
    {"areion256_inverse_x8", 32, areion256_inverse, areion256_inverse_x8, areion256_x8},
    {"areion512_x8", 64, areion512, areion512_x8, areion512_inverse_x8},
    {"areion512_inverse_x8", 64, areion512_inverse, areion512_inverse_x8, areion512_x8},
};

enum { LANES = 8, MAX_BYTES = LANES * 64, CAPACITY = MAX_BYTES + 192 };

static void reference(const struct operation *op, uint8_t *out, const uint8_t *in)
{
    for (size_t i = 0; i < LANES * op->width; i += op->width)
        op->scalar(out + i, in + i);
}

static void check(const struct operation *op, const char *test, size_t trial,
                  const uint8_t *got, const uint8_t *expected, size_t len)
{
    if (memcmp(got, expected, len)) {
        fprintf(stderr, "%s failed %s at trial %zu\n", op->name, test, trial);
        exit(EXIT_FAILURE);
    }
}

static void layouts(const struct operation *op)
{
    _Alignas(64) uint8_t src[CAPACITY], dst[CAPACITY];
    uint8_t original[CAPACITY], expected[CAPACITY];
    uint32_t rng = 0x31415926;
    const size_t n = LANES * op->width;
    for (size_t trial = 0; trial < 1024; ++trial) {
        /* Exercise every offset modulo 64, with canaries on both sides. */
        size_t a = 64 + trial % 64, b = 64 + (trial * 17 + 3) % 64;
        memset(src, 0xa5, sizeof src);
        for (size_t i = 0; i < n; ++i) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            src[a + i] = (uint8_t)rng;
        }
        if (trial == 0)
            for (size_t i = 0; i < n; ++i)
                src[a + i] = (uint8_t)(i / op->width);
        memcpy(original, src, sizeof src);
        memset(dst, 0x5a, sizeof dst);
        memcpy(expected, dst, sizeof dst);
        reference(op, expected + b, src + a);
        op->batch(dst + b, src + a);
        check(op, "disjoint", trial, dst, expected, sizeof dst);
        check(op, "source preservation", trial, src, original, sizeof src);

        memcpy(expected, original, sizeof src);
        memcpy(expected + a, dst + b, n);
        op->batch(src + a, src + a);
        check(op, "in-place", trial, src, expected, sizeof src);
        op->undo(src + a, src + a);
        check(op, "round trip", trial, src, original, sizeof src);
    }
}

static void protect(uint8_t *p, size_t len, int mode)
{
    if (mprotect(p, len, mode)) {
        perror("mprotect");
        exit(EXIT_FAILURE);
    }
}

static void edges(const struct operation *op, uint8_t *src, uint8_t *dst, size_t page)
{
    uint8_t expected[MAX_BYTES];
    size_t n = LANES * op->width;
    for (size_t from = 0; from < 2; ++from) {
        uint8_t *in = src + (from ? page - n : 0);
        for (size_t i = 0; i < n; ++i)
            in[i] = (uint8_t)(i + i / op->width);
        protect(src, page, PROT_READ);
        reference(op, expected, in);
        for (size_t to = 0; to < 2; ++to) {
            uint8_t *out = dst + (to ? page - n : 0);
            memset(out, 0xa5, n);
            op->batch(out, in);
            check(op, "guard pages", 2 * from + to, out, expected, n);
        }
        protect(src, page, PROT_READ | PROT_WRITE);
        op->batch(in, in);
        check(op, "in-place guard pages", from, in, expected, n);
    }
}

int main(void)
{
    long len = sysconf(_SC_PAGESIZE);
    if (len < MAX_BYTES) {
        fputs("Invalid page size\n", stderr);
        return EXIT_FAILURE;
    }
    size_t page = (size_t)len;
    /* Guard | input | guard | output | guard */
    uint8_t *map = mmap(NULL, 5 * page, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (map == MAP_FAILED) {
        perror("mmap");
        return EXIT_FAILURE;
    }
    uint8_t *src = map + page, *dst = map + 3 * page;
    protect(src, page, PROT_READ | PROT_WRITE);
    protect(dst, page, PROT_READ | PROT_WRITE);
    for (size_t i = 0; i < sizeof ops / sizeof ops[0]; ++i) {
        layouts(&ops[i]);
        edges(&ops[i], src, dst, page);
    }
    if (munmap(map, 5 * page)) {
        perror("munmap");
        return EXIT_FAILURE;
    }
    puts("All x8 lanes, alignments, round trips, canaries and guard pages passed.");
    return EXIT_SUCCESS;
}
