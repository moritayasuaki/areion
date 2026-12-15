#define _POSIX_C_SOURCE 200809L
#include "areion.h"
#include "areion_many.h"
#include "areion_x8.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static _Noreturn void usage(void) {
    fputs("Expected 256|512|256-inverse|512-inverse BATCH(1..4096) ROUNDS(1..10000000)\n", stderr);
    exit(2);
}

static size_t count(const char *s, size_t max) {
    size_t n = 0;
    for (; *s; ++s) {
        if (*s < '0' || *s > '9') usage();
        n = n * 10 + (size_t)(*s - '0');
        if (n > max) usage();
    }
    if (!n) usage();
    return n;
}

static uint64_t ns(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts)) {
        perror("clock_gettime");
        exit(1);
    }
    return (uint64_t)ts.tv_sec * UINT64_C(1000000000) + (uint64_t)ts.tv_nsec;
}

#define MEASURE(call) do {                                   \
    uint64_t start = ns();                                   \
    for (size_t i = 0; i < rounds; ++i) call;                \
    elapsed = ns() - start;                                  \
} while (0)

/* Use standalone libraries as controls on exactly the same state array. */
#if defined(LOOP_SCALAR) || defined(LOOP_X8)
#ifdef LOOP_X8
#define GROUPS(fn) do {                                      \
    for (; lane + 8 <= batch; lane += 8) {                   \
        uint8_t *p = buf + lane * stride;                    \
        fn##_x8(p, p);                                       \
    }                                                        \
} while (0)
#else
#define GROUPS(fn) ((void)0)
#endif
#define RUN(fn) do {                                         \
    const size_t stride = len / batch;                       \
    uint64_t start = ns();                                   \
    for (size_t i = 0; i < rounds; ++i) {                    \
        size_t lane = 0;                                     \
        GROUPS(fn);                                          \
        for (; lane < batch; ++lane) {                       \
            uint8_t *p = buf + lane * stride;                \
            fn(p, p);                                        \
        }                                                    \
    }                                                        \
    elapsed = ns() - start;                                  \
} while (0)
#else
#define RUN(fn) do {                                         \
    if (batch == 1) MEASURE(fn(buf, buf));                   \
    else MEASURE(fn##_many(buf, buf, batch));                \
} while (0)
#endif

int main(int argc, char **argv) {
    if (argc != 4) usage();
    const char *op = argv[1];
    const size_t batch = count(argv[2], 4096);
    const size_t rounds = count(argv[3], 10000000);
    const size_t len = batch * (op[0] == '2' ? 32 : 64);
    _Alignas(64) static uint8_t buf[4096 * 64];
    for (size_t i = 0; i < len; ++i) buf[i] = (uint8_t)(i * 29 + 7 + i / 256);
    uint64_t elapsed;
    if (!strcmp(op, "256")) RUN(areion256);
    else if (!strcmp(op, "512")) RUN(areion512);
    else if (!strcmp(op, "256-inverse")) RUN(areion256_inverse);
    else if (!strcmp(op, "512-inverse")) RUN(areion512_inverse);
    else usage();
    printf("%zu %" PRIu64 " ", batch * rounds, elapsed);
    for (size_t i = 0; i < len; ++i) printf("%02x", (unsigned)buf[i]);
    putchar('\n');
    return 0;
}
