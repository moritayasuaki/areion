/* The Risp host exposes whole seconds. Keep only the timed batch here. */
#define _POSIX_C_SOURCE 200809L
#include "areion.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int64_t now_ns(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t) != 0) {
        perror("clock_gettime");
        exit(EXIT_FAILURE);
    }
    return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static void chain(uint8_t *state, int wide, int count) {
    if (wide) {
        for (int i = 0; i < count; ++i)
            areion512(state, state);
    } else {
        for (int i = 0; i < count; ++i)
            areion256(state, state);
    }
}

int main(int argc, char **argv) {
    if (argc != 2 || (strcmp(argv[1], "256") && strcmp(argv[1], "512"))) {
        fputs("expected 256 or 512\n", stderr);
        return EXIT_FAILURE;
    }
    uint8_t state[64] = {0};
    const int wide = !strcmp(argv[1], "512");
    const int calls = 1000000;
    chain(state, wide, 4096);
    const int64_t start = now_ns();
    chain(state, wide, calls);
    const int64_t elapsed = now_ns() - start;
    printf("%d %" PRId64 "\n", calls, elapsed);
    return 0;
}
