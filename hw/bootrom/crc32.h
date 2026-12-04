/*
 * CRC-32 (IEEE 802.3, reflected, poly 0xEDB88320), identical to zlib.crc32.
 */
#ifndef CRC32_H
#define CRC32_H

#include <stdint.h>

void     crc32_init(void);      /* builds the 4 KB of tables in .bss */

/* Raw update on the inverted state: start with 0xFFFFFFFF, finish with ~ */
static inline uint32_t crc32_step(uint32_t state, uint8_t b)
{
    extern uint32_t crc32_table[256];
    return crc32_table[(state ^ b) & 0xffu] ^ (state >> 8);
}

/*
 * Raw update with four bytes at once (slicing-by-4). le_word holds the
 * bytes in memory order (first byte in bits 7:0); the result equals four
 * crc32_step() calls on those bytes.
 */
static inline __attribute__((always_inline))
uint32_t crc32_word(uint32_t state, uint32_t le_word)
{
    extern uint32_t crc32_table[256];
    extern uint32_t crc32_table_s4[3][256];
    uint32_t c = state ^ le_word;
    return crc32_table_s4[2][c & 0xffu] ^
           crc32_table_s4[1][(c >> 8) & 0xffu] ^
           crc32_table_s4[0][(c >> 16) & 0xffu] ^
           crc32_table[c >> 24];
}

/* zlib-compatible: crc32(prev, buf, len); prev = 0 for a fresh CRC */
uint32_t crc32(uint32_t prev, const void *buf, uint32_t len);

#endif /* CRC32_H */
