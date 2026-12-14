/* Exercise the real assembly against inaccessible pages on either side. */
#define _DEFAULT_SOURCE 1
#define _DARWIN_C_SOURCE 1
#include "areion.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

static void protect(uint8_t *p, size_t len, int mode)
{
    if (mprotect(p, len, mode) != 0) {
        perror("mprotect");
        exit(EXIT_FAILURE);
    }
}

static uint8_t *guarded_page(size_t len)
{
    uint8_t *p = mmap(NULL, 3 * len, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (p == MAP_FAILED) {
        perror("mmap");
        exit(EXIT_FAILURE);
    }
    protect(p + len, len, PROT_READ | PROT_WRITE);
    return p + len;
}

static void check(void (*fn)(uint8_t *, const uint8_t *), const char *name,
                  size_t n, size_t len, uint8_t *src, uint8_t *dst)
{
    uint8_t input[64], expected[64];
    for (size_t i = 0; i < n; ++i)
        input[i] = (uint8_t)i;
    fn(expected, input);

    for (int end = 0; end < 2; ++end) {
        uint8_t *in = src + (end ? len - n : 0);
        memcpy(in, input, n);
        protect(src, len, PROT_READ);
        for (int out_end = 0; out_end < 2; ++out_end) {
            uint8_t *out = dst + (out_end ? len - n : 0);
            memset(out, 0xa5, n);
            fn(out, in);
            if (memcmp(out, expected, n) != 0) {
                fprintf(stderr, "%s mismatch at edges %d/%d\n", name, end, out_end);
                exit(EXIT_FAILURE);
            }
        }
        protect(src, len, PROT_READ | PROT_WRITE);
        fn(in, in);
        if (memcmp(in, expected, n) != 0) {
            fprintf(stderr, "%s in-place mismatch at edge %d\n", name, end);
            exit(EXIT_FAILURE);
        }
    }
}

int main(void)
{
    long page = sysconf(_SC_PAGESIZE);
    if (page < 64) {
        fputs("Invalid page size\n", stderr);
        return EXIT_FAILURE;
    }
    size_t len = (size_t)page;
    uint8_t *src = guarded_page(len);
    uint8_t *dst = guarded_page(len);
    check(areion256, "areion256", 32, len, src, dst);
    check(areion256_inverse, "areion256_inverse", 32, len, src, dst);
    check(areion512, "areion512", 64, len, src, dst);
    check(areion512_inverse, "areion512_inverse", 64, len, src, dst);
    if (munmap(src - len, 3 * len) || munmap(dst - len, 3 * len)) {
        perror("munmap");
        return EXIT_FAILURE;
    }
    puts("Guard pages, read-only source and in-place tests passed.");
    return EXIT_SUCCESS;
}
