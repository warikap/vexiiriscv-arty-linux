/*
 * Boot image header, shared by the UART loader and the QSPI boot path.
 *
 * The header is the 24-byte frame header of the UART protocol (see
 * main.c and tools/uart_load.py); the QSPI flash stores the same frames
 * (header + payload) from FLASH_IMG_OFFSET on.
 *
 * Segmented images: an image is a sequence of one or more frames, each
 * with its own header crc and payload crc. Every frame but the last has
 * entry = IMAGE_ENTRY_CONTINUE ("load and expect another frame, do not
 * jump"); the last frame carries the real entry point, which must lie
 * inside that last frame. A single frame with a real entry is the
 * original one-frame format, unchanged. A ROM without segment support
 * rejects IMAGE_ENTRY_CONTINUE as "entry" (not word aligned), so a
 * segmented image fails cleanly on such a ROM.
 *
 * In the flash the frames follow each other, each one starting at the
 * next IMAGE_FLASH_ALIGN boundary after the end of the previous payload
 * (padding bytes are not part of any frame and never sent on the UART).
 *
 * Kept free of hardware accesses so that it also builds on the host.
 */
#ifndef IMAGE_H
#define IMAGE_H

#include <stdint.h>

#define IMAGE_MAGIC         0x4C565242u     /* "BRVL" little-endian */
#define IMAGE_HDR_SIZE      24u
/* entry value of a non-last frame: more frames follow, do not jump */
#define IMAGE_ENTRY_CONTINUE 0xFFFFFFFFu
/* Alignment of the frame start offsets in the flash */
#define IMAGE_FLASH_ALIGN   4u

struct image_hdr {
    uint32_t magic;
    uint32_t load_addr;     /* destination in DDR */
    uint32_t size;          /* payload size in bytes */
    uint32_t entry;         /* jump address, or IMAGE_ENTRY_CONTINUE */
    uint32_t crc_payload;   /* zlib crc32 of the payload */
    uint32_t crc_header;    /* zlib crc32 of the first 20 header bytes */
};

/* Little-endian 32-bit load from a byte buffer */
uint32_t get_le32(const uint8_t *p);

/* 1 when [addr, addr + size) lies inside [DDR_BASE, IMAGE_DDR_END), i.e.
 * in the DDR below the ROM CRC tables (platform.h), 0 otherwise */
int in_ddr(uint32_t addr, uint32_t size);

/*
 * Decode and validate a raw header. Checks, in this order:
 *   "magic"    magic != IMAGE_MAGIC
 *   "hdr-crc"  crc32 of the first 20 bytes != crc_header
 *   "size"     size == 0
 *   "range"    [load_addr, load_addr + size) not inside
 *              [DDR_BASE, IMAGE_DDR_END)
 *   "entry"    entry not word aligned or outside [load_addr, load_addr + size)
 *              (not checked for entry == IMAGE_ENTRY_CONTINUE)
 * Returns NULL when the header is valid (h is always filled in),
 * otherwise the reason string above (the UART protocol "E <reason>").
 * Requires crc32_init() to have been called.
 */
const char *image_parse_header(const uint8_t raw[IMAGE_HDR_SIZE],
                               struct image_hdr *h);

#endif /* IMAGE_H */
