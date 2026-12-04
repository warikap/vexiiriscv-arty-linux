/*
 * Minimal polled driver for the Xilinx AXI UART16550 (PG143).
 * Base address, register offset/stride and the divisor are in platform.h.
 */
#ifndef UART_H
#define UART_H

#include <stdint.h>

/* Register indices (byte offset = index << UART_REG_SHIFT from UART_REGS) */
#define UART_RBR            0   /* R,  DLAB = 0: receive buffer          */
#define UART_THR            0   /* W,  DLAB = 0: transmit holding        */
#define UART_DLL            0   /* RW, DLAB = 1: divisor latch, low      */
#define UART_IER            1   /* RW, DLAB = 0: interrupt enable        */
#define UART_DLM            1   /* RW, DLAB = 1: divisor latch, high     */
#define UART_IIR            2   /* R:  interrupt identification          */
#define UART_FCR            2   /* W:  FIFO control                      */
#define UART_LCR            3   /* RW: line control                      */
#define UART_MCR            4   /* RW: modem control                     */
#define UART_LSR            5   /* R:  line status                       */
#define UART_MSR            6   /* R:  modem status                      */
#define UART_SCR            7   /* RW: scratch                           */

/* LCR */
#define UART_LCR_8N1        0x03u
#define UART_LCR_DLAB       0x80u

/* FCR */
#define UART_FCR_ENABLE     0x01u
#define UART_FCR_RX_RESET   0x02u
#define UART_FCR_TX_RESET   0x04u

/* LSR; OE/PE/FE/BI are cleared by reading LSR */
#define UART_LSR_DR         (1u << 0)   /* RX data ready                  */
#define UART_LSR_OE         (1u << 1)   /* overrun                        */
#define UART_LSR_PE         (1u << 2)   /* parity error                   */
#define UART_LSR_FE         (1u << 3)   /* framing error                  */
#define UART_LSR_BI         (1u << 4)   /* break                          */
#define UART_LSR_THRE       (1u << 5)   /* THR / TX FIFO empty            */
#define UART_LSR_TEMT       (1u << 6)   /* TX FIFO and shift reg. empty   */
#define UART_LSR_RXFE       (1u << 7)   /* error somewhere in the RX FIFO */

void     uart_init(void);
void     uart_putc(char c);
void     uart_puts(const char *s);
void     uart_puthex(uint32_t v);          /* 0x%08x */
void     uart_putdec(uint32_t v);
void     uart_flush_tx(void);              /* wait until the line is idle (TEMT) */
int      uart_rx_ready(void);
uint8_t  uart_getc(void);                  /* blocking */

/* Receive results below 0 */
#define UART_ERR_TIMEOUT    (-1)
#define UART_ERR_OVERRUN    (-2)
#define UART_ERR_FRAME      (-3)           /* framing or parity error */

/* Receive with timeout (in CPU cycles). Returns byte (0..255) or
 * UART_ERR_*. RX errors (overrun/frame/parity) latched by any earlier LSR
 * read are reported first and then cleared. */
int      uart_getc_timeout(uint32_t cycles);

/*
 * Reading LSR clears the hardware OE/PE/FE bits, so every LSR read in this
 * driver ORs them into a sticky software copy.
 *   uart_rx_errors()    returns the sticky UART_LSR_OE/PE/FE bits
 *   uart_clear_errors() clears them
 */
uint32_t uart_rx_errors(void);
void     uart_clear_errors(void);

/* Discard RX bytes until the line has been silent for 'quiet' cycles,
 * then clear the sticky errors. */
void     uart_drain_rx(uint32_t quiet);

#endif /* UART_H */
