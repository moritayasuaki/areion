/* Differential tests for arbitrary batches, including every tail length. */
#define _DEFAULT_SOURCE 1
#define _DARWIN_C_SOURCE 1
#include "areion.h"
#include "areion_many.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

enum { MAX_COUNT = 257, CAPACITY = MAX_COUNT * 64 + 192 };

struct operation {
    const char *name;
    size_t width;
    void (*scalar)(uint8_t *, const uint8_t *);
    void (*many)(uint8_t *, const uint8_t *, size_t);
};

static const struct operation ops[] = {
    {"areion256_many", 32, areion256, areion256_many},
    {"areion256_inverse_many", 32, areion256_inverse, areion256_inverse_many},
    {"areion512_many", 64, areion512, areion512_many},
    {"areion512_inverse_many", 64, areion512_inverse, areion512_inverse_many},
};

static void protect(uint8_t *p, size_t len, int mode)
{
    if (mprotect(p, len, mode)) {
        perror("mprotect");
        exit(EXIT_FAILURE);
    }
}

static void check(const struct operation *op, size_t count, size_t layout,
                  const char *test, const uint8_t *got, const uint8_t *expected,
                  size_t span)
{
    if (memcmp(got, expected, span)) {
        fprintf(stderr, "%s failed %s at count %zu, layout %zu\n",
                op->name, test, count, layout);
        exit(EXIT_FAILURE);
    }
}

static void exercise(const struct operation *op, uint8_t *src, uint8_t *dst,
                     const uint8_t *original, uint8_t *expected, size_t span)
{
    op->many(NULL, NULL, 0);
    for (size_t count = 0; count <= MAX_COUNT; ++count) {
        size_t bytes = count * op->width;
        /* Touch each guard, then vary both offsets modulo 64 with canaries. */
        size_t from[] = {0, span - bytes, 64 + count % 64};
        size_t to[] = {0, span - bytes, 64 + (count * 17 + 3) % 64};
        for (size_t layout = 0; layout < sizeof from / sizeof from[0]; ++layout) {
            size_t a = from[layout], b = to[layout];
            memcpy(src, original, span);
            memset(dst, 0xa5, span);
            memset(expected, 0xa5, span);
            for (size_t i = 0; i < bytes; i += op->width)
                op->scalar(expected + b + i, original + a + i);

            protect(src, span, PROT_READ);
            op->many(dst + b, src + a, count);
            check(op, count, layout, "disjoint", dst, expected, span);
            protect(src, span, PROT_READ | PROT_WRITE);

            /* The disjoint result has been checked against every scalar call. */
            memcpy(expected, original, span);
            if (bytes)
                memcpy(expected + a, dst + b, bytes);
            op->many(src + a, src + a, count);
            check(op, count, layout, "in-place", src, expected, span);
        }
    }
}

int main(void)
{
    long len = sysconf(_SC_PAGESIZE);
    if (len <= 0) {
        fputs("Invalid page size\n", stderr);
        return EXIT_FAILURE;
    }
    size_t page = (size_t)len;
    size_t span = (CAPACITY + page - 1) / page * page;
    size_t total = 2 * span + 3 * page;
    /* Guard | input | guard | output | guard */
    uint8_t *map = mmap(NULL, total, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (map == MAP_FAILED) {
        perror("mmap");
        return EXIT_FAILURE;
    }
    uint8_t *src = map + page, *dst = src + span + page;
    protect(src, span, PROT_READ | PROT_WRITE);
    protect(dst, span, PROT_READ | PROT_WRITE);
    uint8_t *original = malloc(2 * span);
    if (!original) {
        perror("malloc");
        return EXIT_FAILURE;
    }
    uint32_t rng = 0x31415926;
    for (size_t i = 0; i < span; ++i) {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        original[i] = (uint8_t)rng;
    }
    for (size_t i = 0; i < sizeof ops / sizeof ops[0]; ++i)
        exercise(&ops[i], src, dst, original, original + span, span);

    free(original);
    if (munmap(map, total)) {
        perror("munmap");
        return EXIT_FAILURE;
    }
    puts("All batch counts 0..257, alignments, canaries and guard pages passed.");
    return EXIT_SUCCESS;
}
