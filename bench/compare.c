/* Measure two implementations in one process. WIDE compares a batch of eight
 * states with independent scalar calls on the same eight states. */
#define _POSIX_C_SOURCE 200809L
#include "../include/areion.h"
#ifdef WIDE
#include "../include/areion_x8.h"
#define CANDIDATE(fn) fn##_x8
enum { LANES = 8 };
#else
#define CANDIDATE(fn) fn
enum { LANES = 1 };
#endif
#if defined(GMO_WORDS) || (!defined(PROFILE_BASELINE) && !defined(WIDE))
#include <impl-ref.h>
#endif
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef void (*bytes_fn)(uint8_t *, const uint8_t *);
#if defined(PROFILE_BASELINE) && (defined(GMO_WORDS) || defined(WIDE))
#error "Select one comparison mode"
#endif

#ifdef GMO_WORDS
typedef areion_word_t element;
#define BASELINE(fn, gmo) gmo##_ref
#else
typedef uint8_t element;
#ifdef PROFILE_BASELINE
void baseline_areion256(uint8_t *, const uint8_t *);
void baseline_areion512(uint8_t *, const uint8_t *);
void baseline_areion256_inverse(uint8_t *, const uint8_t *);
void baseline_areion512_inverse(uint8_t *, const uint8_t *);
#define BASELINE(fn, gmo) baseline_##fn
#elif defined(WIDE)
#define BASELINE(fn, gmo) fn
#else
#define BASELINE(fn, gmo) gmo##u8_ref
#endif
#endif

typedef void (*reference_fn)(element *, const element *);
typedef element state_buffer[64 * LANES / sizeof(element)];
#define VARIANT(name, size, fn, gmo) {name, LANES * size, CANDIDATE(fn), BASELINE(fn, gmo)}

struct variant {
    const char *name;
    size_t size;
    bytes_fn assembly;
    reference_fn reference;
};

static const struct variant variants[] = {
    VARIANT("256", 32, areion256, permute_areion_256),
    VARIANT("512", 64, areion512, permute_areion_512),
    VARIANT("256-inverse", 32, areion256_inverse, inverse_areion_256),
    VARIANT("512-inverse", 64, areion512_inverse, inverse_areion_512),
};

static int64_t now_ns(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t) != 0) {
        perror("clock_gettime");
        exit(EXIT_FAILURE);
    }
    return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

/* Scalar inputs are contiguous, including the aligned GMO vector version.
 * In-place calls create LANES independent dependency chains on both sides. */
static inline void baseline(reference_fn fn, size_t stride, element *out, const element *in) {
    for (size_t lane = 0; lane < LANES; ++lane)
        fn(out + lane * stride, in + lane * stride);
}

/* Check disjoint and in-place calls on independent inputs before timing.
 * The timed chains are checked separately. */
static int matches(const struct variant *v) {
    _Alignas(64) state_buffer ref_input, reference;
    uint8_t input[64 * LANES], output[64 * LANES];
    const size_t stride = v->size / (LANES * sizeof(element));
    uint32_t rng = 0x31415926;
    for (int t = 0; t < 1024; t++) {
        for (size_t j = 0; j < v->size; j++) {
            rng ^= rng << 13;
            rng ^= rng >> 17;
            rng ^= rng << 5;
            input[j] = (uint8_t)rng;
        }
        memcpy(ref_input, input, v->size);
        v->assembly(output, input);
        baseline(v->reference, stride, reference, ref_input);
        if (memcmp(output, reference, v->size) || memcmp(input, ref_input, v->size))
            return 0;
        v->assembly(input, input);
        baseline(v->reference, stride, ref_input, ref_input);
        if (memcmp(input, output, v->size) || memcmp(ref_input, reference, v->size))
            return 0;
    }
    return 1;
}

/* The Risp counter is in states, so timings always report ns/state. */
enum { WARMUP = 4096 / LANES, STATES = 1000000, CALLS = STATES / LANES };

static int64_t measure(const struct variant *v, int use_ref, uint8_t *result) {
    _Alignas(64) state_buffer x;
    const size_t stride = v->size / (LANES * sizeof(element));
    for (size_t lane = 0; lane < LANES; ++lane)
        memset(x + lane * stride, (int)lane, v->size / LANES);
    int64_t start;
    if (use_ref) {
        reference_fn fn = v->reference;
        for (int i = 0; i < WARMUP; i++) baseline(fn, stride, x, x);
        start = now_ns();
        for (int i = 0; i < CALLS; i++) baseline(fn, stride, x, x);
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
    uint8_t final[2][64 * LANES];
    int64_t ns[2];
    ns[first] = measure(v, first, final[first]);
    ns[1 - first] = measure(v, 1 - first, final[1 - first]);
    if (ns[0] <= 0 || ns[1] <= 0 || memcmp(final[0], final[1], v->size)) {
        fprintf(stderr, "%s invalid timing or mismatched output chain\n", v->name);
        return EXIT_FAILURE;
    }
    printf("%d %" PRId64 " %" PRId64 "\n", STATES, ns[0], ns[1]);
    return 0;
}
