/*
 * Minimal polled driver for the Xilinx AXI Quad SPI with 32-bit transfer
 * words (see qspi.h).
 *
 * Every transfer is one SPI transaction with the slave select held low
 * (manual SS mode): the command word(s) and up to depth - 1 words in total
 * are queued while the master is inhibited, then the master is released
 * and the TX FIFO is refilled with one dummy word for every word taken
 * from the RX FIFO. Keeping (words written - words read) at or below the
 * FIFO depth means neither FIFO can overflow. If the CPU falls behind, the
 * TX FIFO runs empty and SCK simply pauses with SS still asserted, which
 * SPI flashes tolerate.
 *
 * Wire order is MSB first, so a received word holds the first flash byte
 * in bits 31:24; it is byte-swapped into memory order (first byte at the
 * lowest address, i.e. bits 7:0 of a little-endian word).
 */
#include "qspi.h"
#include "platform.h"
#include "crc32.h"

#define QSPI_REG(off)   (*(volatile uint32_t *)(QSPI_BASE + (off)))

/* Master, mode 0, manual slave select, enabled */
#define QSPI_CR_BASE    (QSPI_CR_SPE | QSPI_CR_MASTER | QSPI_CR_MANUAL_SS)

#define SS_NONE         0xFFFFFFFFu
#define SS_FLASH        0xFFFFFFFEu     /* slave 0 selected (active low) */

/* Upper bound for the FIFO depth measurement */
#define QSPI_PROBE_MAX  1024u

/* Max wait for one batch: 128 words take ~0.2 ms at SCK = 20 MHz */
#define QSPI_TIMEOUT    (CPU_HZ / 10u)

/* Bounce buffer for unaligned destinations and the partial last word */
#define QSPI_BOUNCE     64u             /* words */

/* Set once the controller answered the probe: no store may be issued to
 * QSPI_BASE before that, a store bus error would not be recoverable */
static int qspi_present;
/* FIFO depth in words, and the RX batch size (half of it) */
static uint32_t qspi_depth;
static uint32_t qspi_batch;

static inline __attribute__((always_inline)) uint32_t bswap32(uint32_t w)
{
    return (w >> 24) | ((w >> 8) & 0xff00u) |
           ((w & 0xff00u) << 8) | (w << 24);
}

static void qspi_idle(void)
{
    QSPI_REG(QSPI_SPISSR) = SS_NONE;
    QSPI_REG(QSPI_SPICR)  = QSPI_CR_BASE | QSPI_CR_INHIBIT |
                            QSPI_CR_TXRST | QSPI_CR_RXRST;
}

void qspi_stop(void)
{
    if (qspi_present)
        qspi_idle();
}

uint32_t qspi_fifo_depth(void)
{
    return qspi_depth;
}

/*
 * One SPI transaction: send cmd[0..cmd_len) words followed by len dummy
 * words. The len words received during the dummy phase are byte-swapped
 * into memory order, stored to dst (word aligned) and folded into *crc.
 * cmd_len must be below the FIFO depth.
 */
static int qspi_xfer(uint32_t ss, const uint32_t *cmd, uint32_t cmd_len,
                     uint32_t *dst, uint32_t len, uint32_t *crc)
{
    const uint32_t total = cmd_len + len;
    const uint32_t prime = qspi_depth - 1u;
    uint32_t written = 0;
    uint32_t skip = cmd_len;            /* RX words clocked in during cmd */
    uint32_t left = total;              /* RX words still to read */
    uint32_t state = *crc;

    /* Queue command + first dummies while the master is inhibited */
    qspi_idle();
    for (; written < cmd_len; written++)
        QSPI_REG(QSPI_DTR) = cmd[written];
    for (; written < total && written < prime; written++)
        QSPI_REG(QSPI_DTR) = 0;

    QSPI_REG(QSPI_SPISSR) = ss;
    QSPI_REG(QSPI_SPICR)  = QSPI_CR_BASE;       /* release: SCK starts */

    while (left) {
        uint32_t n = left < qspi_batch ? left : qspi_batch;
        uint32_t t0 = rdcycle();

        /* RXOCC holds occupancy - 1 and is valid only when not empty */
        while ((QSPI_REG(QSPI_SPISR) & QSPI_SR_RX_EMPTY) ||
               QSPI_REG(QSPI_RXOCC) + 1u < n) {
            if ((uint32_t)(rdcycle() - t0) > QSPI_TIMEOUT) {
                qspi_idle();
                return QSPI_ERR_TIMEOUT;
            }
        }
        left -= n;

        /*
         * Refill one dummy per word read (never more than total). The
         * dummy is written before the matching DRR read so that the store
         * overlaps the load; this is why at most depth - 1 words are
         * outstanding at a batch start.
         */
        uint32_t refill = total - written;
        if (refill > n)
            refill = n;
        written += refill;

        /* Command phase words are discarded */
        while (skip && n) {
            if (refill) {
                QSPI_REG(QSPI_DTR) = 0;
                refill--;
            }
            (void)QSPI_REG(QSPI_DRR);
            skip--;
            n--;
        }
        n -= refill;

        /* Data phase with refill (steady state) */
        for (uint32_t *end = dst + refill; dst != end; ) {
            QSPI_REG(QSPI_DTR) = 0;
            uint32_t w = bswap32(QSPI_REG(QSPI_DRR));
            *dst++ = w;
            state = crc32_word(state, w);
        }
        /* Data phase, tail of the transfer (everything already queued) */
        for (uint32_t *end = dst + n; dst != end; ) {
            uint32_t w = bswap32(QSPI_REG(QSPI_DRR));
            *dst++ = w;
            state = crc32_word(state, w);
        }
    }

    *crc = state;
    qspi_idle();
    return 0;
}

/* One-word transaction: send tx, return the word received meanwhile */
static int qspi_xfer1(uint32_t ss, uint32_t tx, uint32_t *rx)
{
    uint32_t t0 = rdcycle();

    qspi_idle();
    QSPI_REG(QSPI_DTR)    = tx;
    QSPI_REG(QSPI_SPISSR) = ss;
    QSPI_REG(QSPI_SPICR)  = QSPI_CR_BASE;
    while (QSPI_REG(QSPI_SPISR) & QSPI_SR_RX_EMPTY) {
        if ((uint32_t)(rdcycle() - t0) > QSPI_TIMEOUT) {
            qspi_idle();
            return QSPI_ERR_TIMEOUT;
        }
    }
    *rx = QSPI_REG(QSPI_DRR);
    qspi_idle();
    return 0;
}

int qspi_init(void)
{
    uint32_t sr, n;
    uint32_t dummy;

    /* A bitstream without the controller answers with DECERR: probe the
     * status register with a fault-tolerant load before any store */
    if (probe_read32(QSPI_BASE + QSPI_SPISR, &sr) != 0)
        return QSPI_ERR_NODEV;
    qspi_present = 1;

    QSPI_REG(QSPI_SRR) = QSPI_SRR_RESET;
    qspi_idle();

    /* After reset both FIFOs must be empty and not full */
    sr = QSPI_REG(QSPI_SPISR);
    if ((sr & (QSPI_SR_RX_EMPTY | QSPI_SR_RX_FULL |
               QSPI_SR_TX_EMPTY | QSPI_SR_TX_FULL)) !=
        (QSPI_SR_RX_EMPTY | QSPI_SR_TX_EMPTY))
        return QSPI_ERR_NODEV;

    /* FIFO depth: fill the TX FIFO (master inhibited, nothing is sent)
     * until TX_FULL, then flush it again */
    for (n = 0; n < QSPI_PROBE_MAX &&
                !(QSPI_REG(QSPI_SPISR) & QSPI_SR_TX_FULL); n++)
        QSPI_REG(QSPI_DTR) = 0;
    qspi_idle();
    if (n < 4u)
        return QSPI_ERR_NODEV;
    qspi_depth = n < QSPI_FIFO_MAX ? n : QSPI_FIFO_MAX;
    qspi_batch = qspi_depth / 2u;

    /* STARTUPE2 uses the first USRCCLKO cycles after configuration to
     * switch CCLK over: clock them with the flash deselected */
    return qspi_xfer1(SS_NONE, 0, &dummy);
}

int qspi_read_id(uint32_t *id)
{
    uint32_t w = 0;

    /* One word: the opcode followed by three dummy bytes, during which
     * the flash returns manufacturer, type and capacity (bits 23:0) */
    int rc = qspi_xfer1(SS_FLASH, FLASH_CMD_RDID << 24, &w);
    *id = w & 0x00ffffffu;
    return rc;
}

/* Read len bytes through the bounce buffer (unaligned dst, short tail) */
static int qspi_read_bounce(uint32_t addr, uint8_t *dst, uint32_t len,
                            uint32_t *crc)
{
    uint32_t buf[QSPI_BOUNCE];
    uint32_t state = *crc;

    while (len) {
        uint32_t n = len < sizeof(buf) ? len : sizeof(buf);
        uint32_t cmd = (FLASH_CMD_READ << 24) | (addr & 0x00ffffffu);
        uint32_t dummy = 0;
        int rc = qspi_xfer(SS_FLASH, &cmd, 1, buf, (n + 3u) / 4u, &dummy);
        if (rc)
            return rc;
        const uint8_t *src = (const uint8_t *)buf;
        for (uint32_t i = 0; i < n; i++) {
            dst[i] = src[i];
            state = crc32_step(state, src[i]);
        }
        addr += n;
        dst += n;
        len -= n;
    }
    *crc = state;
    return 0;
}

int qspi_read(uint32_t addr, uint8_t *dst, uint32_t len, uint32_t *crc)
{
    if ((uint32_t)dst & 3u)
        return qspi_read_bounce(addr, dst, len, crc);

    uint32_t words = len / 4u;
    if (words) {
        uint32_t cmd = (FLASH_CMD_READ << 24) | (addr & 0x00ffffffu);
        int rc = qspi_xfer(SS_FLASH, &cmd, 1, (uint32_t *)dst, words, crc);
        if (rc)
            return rc;
    }
    if (len & 3u)
        return qspi_read_bounce(addr + words * 4u, dst + words * 4u,
                                len & 3u, crc);
    return 0;
}
