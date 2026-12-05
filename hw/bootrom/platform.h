/*
 * Arty A7-35 VexiiRiscv SoC: memory map, peripheral registers and
 * cache maintenance helpers.
 */
#ifndef PLATFORM_H
#define PLATFORM_H

#include <stdint.h>

/* ------------------------------------------------------------------ */
/* Memory map                                                          */
/* ------------------------------------------------------------------ */
/* Boot ROM: axi_bram_ctrl (AXI-Lite) + blk_mem_gen on pBus, writable,
 * uncached, executable; holds code, rodata, bss and the stack */
#define BOOTROM_BASE        0x00000000u
#define BOOTROM_SIZE        (32u * 1024u)

/* DDR3 (MIG) on mBus, cached by the write-back L1 D-cache */
#define DDR_BASE            0x80000000u
#define DDR_SIZE            (256u * 1024u * 1024u)
#define DDR_END             (DDR_BASE + DDR_SIZE)      /* exclusive: 0x90000000 */

/* The last 4 KB of the DDR hold the ROM CRC-32 tables (crc32.c). Data
 * accesses to the BRAM go over the uncached pBus (one AXI-Lite round trip
 * per load), while the DDR is cached by the D$: four table lookups per
 * 32-bit word from the BRAM would make the QSPI copy loop CPU bound.
 * Images must end below ROM_DDR_TABLES (checked by image_parse_header and
 * tools/uart_load.py); the area is free for the loaded program after the
 * jump. */
#define ROM_DDR_RESERVE     (4u * 1024u)
#define ROM_DDR_TABLES      (DDR_END - ROM_DDR_RESERVE)    /* 0x8FFFF000 */
#define IMAGE_DDR_END       ROM_DDR_TABLES                 /* exclusive */

#define UART_BASE           0x92000000u     /* AXI UART16550 (PG143) */
#define QSPI_BASE           0x93000000u
#define GPIO_BASE           0x94000000u

/* Inside the VexiiRiscv IP (not used by the ROM, listed for reference) */
#define CLINT_BASE          0xF0010000u
#define PLIC_BASE           0xF0C00000u

/* SPI configuration flash (s25fl128s / mt25ql128, 16 MB, 3-byte addresses):
 *   0x000000 - 0x3FFFFF  FPGA bitstream (written by vivado.mk 'make mcs')
 *   0x400000 - 0xFFFFFF  boot image: one or more UART frames (24-byte
 *                        header + payload each, 4-byte aligned, the last
 *                        one with the real entry), see image.h and
 *                        tools/mk-flash-img.sh */
#define FLASH_SIZE          (16u * 1024u * 1024u)
#define FLASH_IMG_OFFSET    0x00400000u

/* CPU clock = MIG ui_clk = 81.25 MHz (also the mcycle and mtime rate) */
#ifndef CPU_HZ
#define CPU_HZ              81250000u
#endif

/* ------------------------------------------------------------------ */
/* AXI UART16550 (Xilinx axi_uart16550, PG143)                         */
/*   The 16550 registers start at UART_BASE + UART_REG_OFFSET and are  */
/*   spaced 4 bytes apart (32-bit accesses, data in bits [7:0]); the    */
/*   same layout as reg-offset/reg-shift = 0x1000/2 in the Linux DTS.   */
/*   The baud clock is s_axi_aclk = CPU_HZ (no external XIN).           */
/* ------------------------------------------------------------------ */
#define UART_REG_OFFSET     0x1000u
#define UART_REG_SHIFT      2u
#define UART_REGS           (UART_BASE + UART_REG_OFFSET)

#ifndef UART_BAUD
#define UART_BAUD           500000u
#endif

/* Divisor latch = round(CPU_HZ / (16 * UART_BAUD)); 10 for 81.25 MHz
 * and 500000 bd, giving 507812 bd (+1.56 %) */
#define UART_DIVISOR        ((CPU_HZ + 8u * UART_BAUD) / (16u * UART_BAUD))
#define UART_BAUD_ACTUAL    (CPU_HZ / (16u * UART_DIVISOR))

_Static_assert(UART_DIVISOR >= 1u && UART_DIVISOR <= 0xffffu,
               "UART divisor out of the 16-bit range");
/* Keep the actual rate within 2 % of UART_BAUD */
_Static_assert((unsigned long long)UART_BAUD * 16u * UART_DIVISOR * 50u
                   <= (unsigned long long)CPU_HZ * 51u &&
               (unsigned long long)UART_BAUD * 16u * UART_DIVISOR * 50u
                   >= (unsigned long long)CPU_HZ * 49u,
               "UART baud error above 2 % for this CPU_HZ / UART_BAUD");

/* ------------------------------------------------------------------ */
/* AXI GPIO (Xilinx axi_gpio, dual channel)                            */
/*   channel 1 (DATA 0x0, TRI 0x4): sw[3:0],   inputs                  */
/*   channel 2 (DATA 0x8, TRI 0xC): led[3:1],  outputs (bit 0 = LED1)  */
/* LED0 is driven by hardware (MIG init_calib_complete).               */
/* ------------------------------------------------------------------ */
#define GPIO_DATA1          (*(volatile uint32_t *)(GPIO_BASE + 0x0))
#define GPIO_TRI1           (*(volatile uint32_t *)(GPIO_BASE + 0x4))
#define GPIO_DATA2          (*(volatile uint32_t *)(GPIO_BASE + 0x8))
#define GPIO_TRI2           (*(volatile uint32_t *)(GPIO_BASE + 0xC))

#define GPIO_SW             GPIO_DATA1
#define GPIO_LED            GPIO_DATA2
#define GPIO_LED_TRI        GPIO_TRI2

#define LED_RX              (1u << 0)   /* LED1: image reception active  */
#define LED_ACT             (1u << 1)   /* LED2: toggles per block       */
#define LED_ERR             (1u << 2)   /* LED3: error                   */

#define SW_BOOT_QSPI        (1u << 0)   /* sw[0]: 1 = boot from QSPI (E6) */

/* ------------------------------------------------------------------ */
/* CSR access                                                          */
/* ------------------------------------------------------------------ */
#define csr_read(csr)                                            \
    ({ uint32_t __v;                                             \
       __asm__ volatile ("csrr %0, " #csr : "=r"(__v));          \
       __v; })

#define csr_write(csr, val)                                      \
    __asm__ volatile ("csrw " #csr ", %0" :: "r"((uint32_t)(val)) : "memory")

/* Cycle counter (low 32 bits of mcycle, CPU_HZ rate) */
static inline uint32_t rdcycle(void)
{
    uint32_t v;
    __asm__ volatile ("rdcycle %0" : "=r"(v));
    return v;
}

/* Full 64-bit mcycle (the low half wraps after 52.9 s at 81.25 MHz) */
static inline uint64_t rdcycle64(void)
{
    uint32_t hi, lo, hi2;

    do {
        hi  = csr_read(mcycleh);
        lo  = csr_read(mcycle);
        hi2 = csr_read(mcycleh);
    } while (hi != hi2);
    return ((uint64_t)hi << 32) | lo;
}

/* ------------------------------------------------------------------ */
/* Cache maintenance                                                   */
/*                                                                     */
/* VexiiRiscv L1: I$ and D$ 4 KiB each, 1 way, 64 B lines, D$          */
/* write-back, no coherency, no L2. Without coherency fence.i writes   */
/* back the whole D$ and then invalidates the I$ (E1.2, confirmed in   */
/* simulation E1.1-V), so 'fence; fence.i' is both necessary and       */
/* sufficient before executing code that was written through the D$.   */
/* fence.i does NOT invalidate the D$: lines stay valid (clean).       */
/* ------------------------------------------------------------------ */
#define DCACHE_SIZE         (4u * 1024u)
#define DCACHE_LINE         64u

/* Write back the D$ and invalidate the I$ */
static inline void sync_icache(void)
{
    __asm__ volatile ("fence\n\tfence.i" ::: "memory");
}

#endif /* PLATFORM_H */
