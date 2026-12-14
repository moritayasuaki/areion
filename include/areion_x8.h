#ifndef AREION_X8_H
#define AREION_X8_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Eight independent states in scalar byte order, with no padding. Supply
 * 8 x 32 bytes for Areion-256 or 8 x 64 bytes for Areion-512 on each side.
 * Buffers may be unaligned and must be identical or disjoint. Use a build
 * compatible with the host CPU and OS. These are unkeyed permutations. */
void areion256_x8(uint8_t *out, const uint8_t *in);
void areion256_inverse_x8(uint8_t *out, const uint8_t *in);
void areion512_x8(uint8_t *out, const uint8_t *in);
void areion512_inverse_x8(uint8_t *out, const uint8_t *in);

#ifdef __cplusplus
}
#endif

#endif
