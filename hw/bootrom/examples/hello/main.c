/*
 * Hello example: runs from DDR, prints a greeting through the AXI UART16550
 * and blinks led[3:1] (GPIO channel 2; LED0 is init_calib_complete).
 * The UART is not re-initialised: the boot ROM has already programmed it
 * (8N1, UART_BAUD, FIFOs on, interrupts off); only the polled TX/RX
 * routines of the ROM driver (../../uart.c, same platform.h) are used.
 * Used to test the boot ROM UART loader (E2.3 simulation, E3.5 board).
 */
#include <stdint.h>
#include "platform.h"
#include "uart.h"

static void delay_ms(uint32_t ms)
{
    uint32_t t0 = rdcycle();
    while ((uint32_t)(rdcycle() - t0) < ms * (CPU_HZ / 1000u))
        ;
}

int main(uint32_t hartid, uint32_t arg1)
{
    uart_puts("\nHello from DDR (VexiiRiscv Arty A7-35)\n");
    uart_puts("hart=");
    uart_putdec(hartid);
    uart_puts(" a1=");
    uart_puthex(arg1);
    uart_puts(" pc=");
    uart_puthex((uint32_t)(uintptr_t)&main);
    uart_puts("\n");

    GPIO_LED_TRI = 0;
    uint32_t n = 0;
    for (;;) {
        GPIO_LED = 1u << (n % 3u);
        uart_puts("blink ");
        uart_putdec(n);
        uart_puts("\n");
        n++;
        delay_ms(500);
    }
}
