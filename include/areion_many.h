#ifndef AREION_MANY_H
#define AREION_MANY_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Process count contiguous 32-byte (256) or 64-byte (512) states in order.
 * The ranges must be identical or disjoint and fit in the address space.
 * No alignment requirement. With count zero, both pointers may be NULL. */
void areion256_many(uint8_t *out, const uint8_t *in, size_t count);
void areion256_inverse_many(uint8_t *out, const uint8_t *in, size_t count);
void areion512_many(uint8_t *out, const uint8_t *in, size_t count);
void areion512_inverse_many(uint8_t *out, const uint8_t *in, size_t count);

#ifdef __cplusplus
}
#endif

#endif
