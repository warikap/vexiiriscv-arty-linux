/*
 * CRC-32 (zlib compatible). The byte table and the three extra
 * slicing-by-4 tables are generated at boot, which keeps the ROM image
 * small; in the ROM they live in the last 4 KB of the DDR (see crc32.h).
 */
#include "crc32.h"

#ifndef CRC32_TABLES_IN_DDR
uint32_t crc32_table[256];
uint32_t crc32_table_s4[3][256];
#endif

void crc32_init(void)
{
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int k = 0; k < 8; k++)
            c = (c & 1u) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
        crc32_table[i] = c;
    }
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = crc32_table[i];
        for (int k = 0; k < 3; k++) {
            c = (c >> 8) ^ crc32_table[c & 0xffu];
            crc32_table_s4[k][i] = c;
        }
    }
}

uint32_t crc32(uint32_t prev, const void *buf, uint32_t len)
{
    const uint8_t *p = (const uint8_t *)buf;
    uint32_t s = ~prev;
    while (len--)
        s = crc32_step(s, *p++);
    return ~s;
}
