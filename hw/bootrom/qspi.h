/*
 * Minimal polled driver for the Xilinx AXI Quad SPI (PG153) in legacy
 * AXI4-Lite mode, standard (x1) SPI, C_NUM_TRANSFER_BITS = 32, master,
 * manual slave select, CPOL = CPHA = 0, one slave (the configuration
 * flash behind STARTUPE2).
 *
 * Every DTR/DRR access moves one 32-bit word, MSB first on the wire: the
 * byte in bits 31:24 is sent (and received) first. The ROM is built
 * together with the bitstream, the 8-bit transfer mode is not supported.
 */
#ifndef QSPI_H
#define QSPI_H

#include <stdint.h>

/* Register offsets (legacy mode) */
#define QSPI_SRR            0x40    /* software reset (write 0x0A)        */
#define QSPI_SPICR          0x60    /* control                            */
#define QSPI_SPISR          0x64    /* status                             */
#define QSPI_DTR            0x68    /* TX FIFO                            */
#define QSPI_DRR            0x6C    /* RX FIFO                            */
#define QSPI_SPISSR         0x70    /* slave select, active low           */
#define QSPI_TXOCC          0x74    /* TX FIFO occupancy - 1              */
#define QSPI_RXOCC          0x78    /* RX FIFO occupancy - 1              */

#define QSPI_SRR_RESET      0x0000000Au

/* SPICR bits */
#define QSPI_CR_LOOP        (1u << 0)
#define QSPI_CR_SPE         (1u << 1)
#define QSPI_CR_MASTER      (1u << 2)
#define QSPI_CR_CPOL        (1u << 3)
#define QSPI_CR_CPHA        (1u << 4)
#define QSPI_CR_TXRST       (1u << 5)
#define QSPI_CR_RXRST       (1u << 6)
#define QSPI_CR_MANUAL_SS   (1u << 7)
#define QSPI_CR_INHIBIT     (1u << 8)
#define QSPI_CR_LSB_FIRST   (1u << 9)

/* SPISR bits */
#define QSPI_SR_RX_EMPTY    (1u << 0)
#define QSPI_SR_RX_FULL     (1u << 1)
#define QSPI_SR_TX_EMPTY    (1u << 2)
#define QSPI_SR_TX_FULL     (1u << 3)
#define QSPI_SR_MODF        (1u << 4)

/* Largest FIFO depth (in words) the driver will use; the real depth is
 * measured by qspi_init() (TX FIFO filled until TX_FULL) */
#define QSPI_FIFO_MAX       256u

/* Flash commands common to s25fl128s and mt25ql128 (x1, 3-byte address) */
#define FLASH_CMD_RDID      0x9Fu
#define FLASH_CMD_READ      0x03u

/* Results below 0 */
#define QSPI_ERR_NODEV      (-1)    /* bus error / unexpected status      */
#define QSPI_ERR_TIMEOUT    (-2)    /* RX FIFO did not fill in time       */

/*
 * Probe and reset the controller, measure the FIFO depth, configure
 * master / manual SS / mode 0 and clock one dummy word with the slave
 * deselected (STARTUPE2 swallows the first USRCCLKO edges after
 * configuration).
 * Returns 0 or QSPI_ERR_NODEV (no controller at QSPI_BASE: the bus error
 * is caught, see probe_read32 in start.S) or QSPI_ERR_TIMEOUT.
 */
int qspi_init(void);

/* Read the 3-byte JEDEC ID (manufacturer << 16 | type << 8 | capacity) */
int qspi_read_id(uint32_t *id);

/* FIFO depth in words found by qspi_init() (0 before) */
uint32_t qspi_fifo_depth(void);

/*
 * Read len bytes from flash address addr (READ 0x03, SS held low) into
 * dst, updating the raw crc32 state *crc with every byte. A word-aligned
 * dst is filled with word stores directly from the FIFO; a trailing
 * partial word or an unaligned dst goes through a small bounce buffer.
 * May read up to 3 bytes past addr + len from the flash (not stored).
 * Returns 0 or QSPI_ERR_TIMEOUT.
 */
int qspi_read(uint32_t addr, uint8_t *dst, uint32_t len, uint32_t *crc);

/* Deselect the flash and stop the controller (before falling back) */
void qspi_stop(void);

/* start.S: guarded 32-bit load. Returns 0 and stores the word in *val,
 * or -1 when the load caused an access fault (e.g. AXI DECERR). */
int probe_read32(uint32_t addr, uint32_t *val);

#endif /* QSPI_H */
