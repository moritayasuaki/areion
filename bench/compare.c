/* Measure the native assembly and unmodified GMO functions in one process.
 * Build either against their byte wrapper or their aligned vector entry point. */
#define _POSIX_C_SOURCE 200809L
#include "../include/areion.h"
#include <impl-ref.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef void (*bytes_fn)(uint8_t *, const uint8_t *);
#ifdef GMO_WORDS
typedef void (*reference_fn)(areion_word_t *, const areion_word_t *);
#define REF(f) f##_ref
#define BUFFER(x) (x)
#else
typedef bytes_fn reference_fn;
#define REF(f) f##u8_ref
#define BUFFER(x) ((uint8_t *)(x))
#endif

struct variant {
    const char *name;
    size_t size;
    bytes_fn assembly;
    reference_fn reference;
};

static const struct variant variants[] = {
    {"256", 32, areion256, REF(permute_areion_256)},
    {"512", 64, areion512, REF(permute_areion_512)},
    {"256-inverse", 32, areion256_inverse, REF(inverse_areion_256)},
    {"512-inverse", 64, areion512_inverse, REF(inverse_areion_512)},
};

static int64_t now_ns(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t) != 0) {
        perror("clock_gettime");
        exit(EXIT_FAILURE);
    }
    return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

/* Compare standalone outputs before measuring. The timed chains are
 * checked separately so a wrong in-place implementation cannot win. */
static int matches(const struct variant *v) {
    areion_word_t input[4], reference[4];
    uint8_t output[64];
    uint32_t rng = 0x31415926;
    for (int t = 0; t < 1024; t++) {
        for (size_t j = 0; j < v->size; j++) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            ((uint8_t *)input)[j] = (uint8_t)rng;
        }
        v->assembly(output, (const uint8_t *)input);
        v->reference(BUFFER(reference), BUFFER(input));
        if (memcmp(output, reference, v->size) != 0) return 0;
    }
    return 1;
}

enum { WARMUP = 4096, CALLS = 1000000 };

static int64_t measure(const struct variant *v, int use_ref, uint8_t *result) {
    _Alignas(64) areion_word_t x[4];
    memset(x, 0, sizeof x);
    int64_t start;
    if (use_ref) {
        reference_fn fn = v->reference;
        for (int i = 0; i < WARMUP; i++) fn(BUFFER(x), BUFFER(x));
        start = now_ns();
        for (int i = 0; i < CALLS; i++) fn(BUFFER(x), BUFFER(x));
    } else {
        bytes_fn fn = v->assembly;
        uint8_t *p = (uint8_t *)x;
        for (int i = 0; i < WARMUP; i++) fn(p, p);
        start = now_ns();
        for (int i = 0; i < CALLS; i++) fn(p, p);
    }
    int64_t elapsed = now_ns() - start;
    memcpy(result, x, v->size);
    return elapsed;
}

int main(int argc, char **argv) {
    const struct variant *v = NULL;
    if (argc == 3) {
        for (size_t i = 0; i < sizeof variants / sizeof variants[0]; i++)
            if (!strcmp(argv[1], variants[i].name)) v = &variants[i];
    }
    if (!v || (strcmp(argv[2], "ab") && strcmp(argv[2], "ba"))) {
        fputs("Expected 256|512|256-inverse|512-inverse and ab|ba\n", stderr);
        return EXIT_FAILURE;
    }
    if (!matches(v)) {
        fprintf(stderr, "%s failed differential checks\n", v->name);
        return EXIT_FAILURE;
    }
    const int first = argv[2][0] == 'b';
    uint8_t final[2][64];
    int64_t ns[2];
    ns[first] = measure(v, first, final[first]);
    ns[1 - first] = measure(v, 1 - first, final[1 - first]);
    if (ns[0] <= 0 || ns[1] <= 0 || memcmp(final[0], final[1], v->size)) {
        fprintf(stderr, "%s invalid timing or mismatched output chain\n", v->name);
        return EXIT_FAILURE;
    }
    printf("%d %" PRId64 " %" PRId64 "\n", CALLS, ns[0], ns[1]);
    return 0;
}
