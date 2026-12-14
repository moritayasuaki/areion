#ifndef AREION_ASM_H
#define AREION_ASM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Supply 32 bytes for Areion-256 or 64 for Areion-512. Input and output
 * may be unaligned and may overlap. The CPU must support the chosen ISA.
 * These are unkeyed permutations for research, not authenticated encryption. */
void areion256(uint8_t *out, const uint8_t *in);
void areion256_inverse(uint8_t *out, const uint8_t *in);
void areion512(uint8_t *out, const uint8_t *in);
void areion512_inverse(uint8_t *out, const uint8_t *in);

#ifdef __cplusplus
}
#endif

#endif
