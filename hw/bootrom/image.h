/*
 * Boot image header, shared by the UART loader and the QSPI boot path.
 *
 * The header is the 24-byte frame header of the UART protocol (see
 * main.c and tools/uart_load.py); the QSPI flash stores exactly the same
 * frame (header + payload) at FLASH_IMG_OFFSET.
 *
 * Kept free of hardware accesses so that it also builds on the host.
 */
#ifndef IMAGE_H
#define IMAGE_H

#include <stdint.h>

#define IMAGE_MAGIC         0x4C565242u     /* "BRVL" little-endian */
#define IMAGE_HDR_SIZE      24u

struct image_hdr {
    uint32_t magic;
    uint32_t load_addr;     /* destination in DDR */
    uint32_t size;          /* payload size in bytes */
    uint32_t entry;         /* jump address */
    uint32_t crc_payload;   /* zlib crc32 of the payload */
    uint32_t crc_header;    /* zlib crc32 of the first 20 header bytes */
};

/* Little-endian 32-bit load from a byte buffer */
uint32_t get_le32(const uint8_t *p);

/* 1 when [addr, addr + size) lies inside DDR, 0 otherwise */
int in_ddr(uint32_t addr, uint32_t size);

/*
 * Decode and validate a raw header. Checks, in this order:
 *   "magic"    magic != IMAGE_MAGIC
 *   "hdr-crc"  crc32 of the first 20 bytes != crc_header
 *   "size"     size == 0
 *   "range"    [load_addr, load_addr + size) not inside DDR
 *   "entry"    entry not word aligned or outside [load_addr, load_addr + size)
 * Returns NULL when the header is valid (h is always filled in),
 * otherwise the reason string above (the UART protocol "E <reason>").
 * Requires crc32_init() to have been called.
 */
const char *image_parse_header(const uint8_t raw[IMAGE_HDR_SIZE],
                               struct image_hdr *h);

#endif /* IMAGE_H */
