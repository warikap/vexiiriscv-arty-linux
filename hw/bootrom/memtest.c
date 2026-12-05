/*
 * Quick DDR test.
 *
 * DDR (0x80000000-0x8FFFFFFF) is cached by the 4 KiB write-back D-cache.
 * To make sure reads come from the DRAM and not from the cache, every
 * write phase is followed by dram_sync(): 'fence; fence.i' writes back all
 * dirty lines, then reading an eviction window (outside the tested range,
 * larger than the cache) replaces every line, so the verify phase misses
 * in the cache. The default test size (1 MB) is also much larger than the
 * cache.
 *
 * Tests:
 *   1. address pattern     word[a] = a
 *   2. inverted address    word[a] = ~a
 *   3. walking 1 / 0       32 words with 1<<i, 32 words with ~(1<<i)
 *   4. byte/halfword lanes sub-word stores read back as words
 */
#include "memtest.h"
#include "platform.h"
#include "uart.h"

/* Eviction window: 4x the D-cache, read with a stride below the line size */
#define EVICT_BYTES     (4u * DCACHE_SIZE)
#define EVICT_STRIDE    32u

/* main.c tests [DDR_BASE, DDR_BASE + MEMTEST_SIZE); the eviction window
 * then goes right after the range and must stay inside the DDR (with
 * base == DDR_BASE there is no room for it before the range). */
#if MEMTEST_SIZE > DDR_SIZE - ROM_DDR_RESERVE - EVICT_BYTES
#error "MEMTEST_SIZE too large: the eviction window would reach the ROM CRC tables"
#endif
#if MEMTEST_SIZE < 256u || (MEMTEST_SIZE % 4u) != 0
#error "MEMTEST_SIZE must be a multiple of 4 and at least 256 bytes"
#endif

static uint32_t evict_base;

/* Write back the D-cache and evict every line (see the header comment) */
static void dram_sync(void)
{
    volatile const uint32_t *p = (volatile const uint32_t *)evict_base;
    uint32_t sink = 0;

    sync_icache();
    for (uint32_t off = 0; off < EVICT_BYTES; off += EVICT_STRIDE)
        sink += p[off / 4u];
    __asm__ volatile ("" :: "r"(sink));
}

struct mt_state {
    uint32_t errors;
    uint32_t first_addr;
    uint32_t first_exp;
    uint32_t first_got;
};

static void mt_check(struct mt_state *st, uint32_t addr, uint32_t exp, uint32_t got)
{
    if (exp == got)
        return;
    if (st->errors == 0) {
        st->first_addr = addr;
        st->first_exp  = exp;
        st->first_got  = got;
    }
    st->errors++;
}

static void mt_pattern(struct mt_state *st, uint32_t base, uint32_t size, uint32_t xor)
{
    volatile uint32_t *p = (volatile uint32_t *)base;
    uint32_t n = size / 4u;

    for (uint32_t i = 0; i < n; i++)
        p[i] = (base + i * 4u) ^ xor;
    dram_sync();
    for (uint32_t i = 0; i < n; i++) {
        uint32_t a = base + i * 4u;
        mt_check(st, a, a ^ xor, p[i]);
    }
}

static void mt_walking(struct mt_state *st, uint32_t base)
{
    volatile uint32_t *p = (volatile uint32_t *)base;

    for (uint32_t i = 0; i < 32; i++) {
        p[i]      = 1u << i;
        p[32 + i] = ~(1u << i);
    }
    dram_sync();
    for (uint32_t i = 0; i < 32; i++) {
        mt_check(st, base + i * 4u, 1u << i, p[i]);
        mt_check(st, base + (32 + i) * 4u, ~(1u << i), p[32 + i]);
    }
}

static void mt_lanes(struct mt_state *st, uint32_t base)
{
    volatile uint32_t *w = (volatile uint32_t *)base;
    volatile uint8_t  *b = (volatile uint8_t *)base;
    volatile uint16_t *h = (volatile uint16_t *)(base + 8);

    w[0] = 0; w[1] = 0; w[2] = 0; w[3] = 0;
    b[0] = 0x11; b[1] = 0x22; b[2] = 0x33; b[3] = 0x44;   /* word 0 */
    b[5] = 0xa5;                                         /* word 1 lane 1 */
    h[0] = 0xbeef; h[3] = 0xcafe;                        /* words 2, 3 */
    dram_sync();
    mt_check(st, base + 0,  0x44332211u, w[0]);
    mt_check(st, base + 4,  0x0000a500u, w[1]);
    mt_check(st, base + 8,  0x0000beefu, w[2]);
    mt_check(st, base + 12, 0xcafe0000u, w[3]);
}

uint32_t memtest_run(uint32_t base, uint32_t size)
{
    struct mt_state st = { 0, 0, 0, 0 };
    uint32_t t0 = rdcycle();

    /* Eviction window right after the tested range, else right before it */
    if (size <= DDR_END - base && EVICT_BYTES <= DDR_END - base - size) {
        evict_base = base + size;
    } else if (base >= DDR_BASE + EVICT_BYTES) {
        evict_base = base - EVICT_BYTES;
    } else {
        /* unreachable for the build-time checked MEMTEST_SIZE */
        uart_puts("DDR test: no room for the eviction window\n");
        return 1;
    }

    uart_puts("DDR test ");
    uart_puthex(base);
    uart_puts(" +");
    uart_putdec(size >> 10);
    uart_puts(" KB: ");

    mt_pattern(&st, base, size, 0);
    uart_putc('.');
    mt_pattern(&st, base, size, 0xffffffffu);
    uart_putc('.');
    mt_walking(&st, base);
    /* repeat the walking bits at the end of the tested window */
    mt_walking(&st, base + size - 64u * 4u);
    uart_putc('.');
    mt_lanes(&st, base);
    uart_putc('.');

    uint32_t ms = (rdcycle() - t0) / (CPU_HZ / 1000u);

    if (st.errors == 0) {
        uart_puts(" PASS (");
        uart_putdec(ms);
        uart_puts(" ms)\n");
    } else {
        uart_puts(" FAIL: ");
        uart_putdec(st.errors);
        uart_puts(" errors, first at ");
        uart_puthex(st.first_addr);
        uart_puts(" exp ");
        uart_puthex(st.first_exp);
        uart_puts(" got ");
        uart_puthex(st.first_got);
        uart_puts("\n");
    }
    return st.errors;
}
