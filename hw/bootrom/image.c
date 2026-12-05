/*
 * Boot image header decoding and validation (see image.h).
 */
#include <stddef.h>
#include "image.h"
#include "crc32.h"
#include "platform.h"

uint32_t get_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

int in_ddr(uint32_t addr, uint32_t size)
{
    if (addr < DDR_BASE || addr >= IMAGE_DDR_END)
        return 0;
    return size <= IMAGE_DDR_END - addr;
}

const char *image_parse_header(const uint8_t raw[IMAGE_HDR_SIZE],
                               struct image_hdr *h)
{
    h->magic       = get_le32(&raw[0]);
    h->load_addr   = get_le32(&raw[4]);
    h->size        = get_le32(&raw[8]);
    h->entry       = get_le32(&raw[12]);
    h->crc_payload = get_le32(&raw[16]);
    h->crc_header  = get_le32(&raw[20]);

    if (h->magic != IMAGE_MAGIC)
        return "magic";
    if (crc32(0, raw, 20) != h->crc_header)
        return "hdr-crc";
    if (h->size == 0)
        return "size";
    if (!in_ddr(h->load_addr, h->size))
        return "range";
    if (h->entry == IMAGE_ENTRY_CONTINUE)
        return NULL;
    /* size >= 1 and the range check above guarantee no overflow here */
    if ((h->entry & 3u) || h->entry < h->load_addr ||
        h->entry - h->load_addr >= h->size)
        return "entry";
    return NULL;
}
