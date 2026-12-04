/*
 * Minimal polled driver for the Xilinx AXI UART16550 (PG143).
 * uart_init() programs 8N1, UART_BAUD (divisor from platform.h) and the
 * FIFOs; interrupts stay disabled (IER = 0). Programs started by the ROM
 * (hello, OpenSBI) inherit this configuration.
 */
#include "uart.h"
#include "platform.h"

#define UART_REG(idx)   (*(volatile uint32_t *)(UART_REGS + ((idx) << UART_REG_SHIFT)))
#define UART_LSR_ERRS   (UART_LSR_OE | UART_LSR_PE | UART_LSR_FE)

/* Sticky copy of the error bits (cleared in hardware by each LSR read) */
static uint32_t rx_errors;

static uint32_t lsr_read(void)
{
    uint32_t st = UART_REG(UART_LSR);
    rx_errors |= st & UART_LSR_ERRS;
    return st;
}

void uart_init(void)
{
    UART_REG(UART_IER) = 0;                         /* polled mode */
    UART_REG(UART_LCR) = UART_LCR_DLAB;
    UART_REG(UART_DLL) = UART_DIVISOR & 0xffu;
    UART_REG(UART_DLM) = (UART_DIVISOR >> 8) & 0xffu;
    UART_REG(UART_LCR) = UART_LCR_8N1;              /* DLAB = 0 */
    UART_REG(UART_FCR) = UART_FCR_ENABLE | UART_FCR_RX_RESET | UART_FCR_TX_RESET;
    UART_REG(UART_MCR) = 0;                         /* no loopback, no flow control */
    (void)UART_REG(UART_LSR);                       /* clear hardware error bits */
    rx_errors = 0;
}

void uart_putc(char c)
{
    while (!(lsr_read() & UART_LSR_THRE))
        ;
    UART_REG(UART_THR) = (uint8_t)c;
}

void uart_puts(const char *s)
{
    while (*s) {
        if (*s == '\n')
            uart_putc('\r');
        uart_putc(*s++);
    }
}

void uart_puthex(uint32_t v)
{
    static const char hex[] = "0123456789abcdef";
    uart_putc('0');
    uart_putc('x');
    for (int i = 28; i >= 0; i -= 4)
        uart_putc(hex[(v >> i) & 0xf]);
}

void uart_putdec(uint32_t v)
{
    char buf[11];
    int n = 0;
    do {
        buf[n++] = (char)('0' + v % 10u);
        v /= 10u;
    } while (v);
    while (n)
        uart_putc(buf[--n]);
}

void uart_flush_tx(void)
{
    while (!(lsr_read() & UART_LSR_TEMT))
        ;
}

uint32_t uart_rx_errors(void)
{
    (void)lsr_read();
    return rx_errors;
}

void uart_clear_errors(void)
{
    (void)lsr_read();
    rx_errors = 0;
}

int uart_rx_ready(void)
{
    return (lsr_read() & UART_LSR_DR) != 0;
}

uint8_t uart_getc(void)
{
    while (!(lsr_read() & UART_LSR_DR))
        ;
    return (uint8_t)UART_REG(UART_RBR);
}

/*
 * Slow path of uart_getc_timeout(): 'st' is the LSR value already read by
 * the fast path. Kept out of line so that the fast path stays a leaf
 * function without stack traffic (the stack lives in the uncached BRAM).
 */
static int __attribute__((noinline)) getc_timeout_slow(uint32_t cycles, uint32_t st)
{
    uint32_t t0 = rdcycle();
    rx_errors |= st & UART_LSR_ERRS;
    for (;;) {
        if (rx_errors) {
            /* overrun takes precedence: it means bytes were lost */
            int err = (rx_errors & UART_LSR_OE) ? UART_ERR_OVERRUN
                                                : UART_ERR_FRAME;
            rx_errors = 0;
            return err;
        }
        if (st & UART_LSR_DR)
            return (int)(UART_REG(UART_RBR) & 0xffu);
        if ((uint32_t)(rdcycle() - t0) > cycles)
            return UART_ERR_TIMEOUT;
        st = lsr_read();
    }
}

/*
 * Fast path for frame reception: a byte is waiting, no new and no sticky
 * error. Costs three uncached pBus reads (LSR, rx_errors, RBR); same result
 * as the slow path in this case.
 */
int uart_getc_timeout(uint32_t cycles)
{
    uint32_t st = UART_REG(UART_LSR);
    if ((st & (UART_LSR_DR | UART_LSR_ERRS)) == UART_LSR_DR && rx_errors == 0)
        return (int)(UART_REG(UART_RBR) & 0xffu);
    return getc_timeout_slow(cycles, st);
}

void uart_drain_rx(uint32_t quiet)
{
    uint32_t t0 = rdcycle();
    while ((uint32_t)(rdcycle() - t0) <= quiet) {
        if (lsr_read() & UART_LSR_DR) {
            (void)UART_REG(UART_RBR);
            t0 = rdcycle();
        }
    }
    uart_clear_errors();
}
