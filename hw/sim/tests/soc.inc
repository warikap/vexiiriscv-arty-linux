/* Shared definitions for the bare-metal tests on tb/tb_soc.cpp.
 * Console output goes through the testbench control block (no UART TX,
 * so the UART-Lite TX-empty interrupt never fires in these tests). */
.equ UART_BASE,     0x92000000
.equ UART_RX,       0x0
.equ UART_STAT,     0x8
.equ UART_CTRL,     0xC
.equ SIMCTL,        0x9F000000
.equ SIM_FINISH,    0x00
.equ SIM_PUTC,      0x04
.equ SIM_CYCLE,     0x08
.equ SIM_VALUE,     0x0C
.equ SIM_RXBYTE,    0x10
.equ SIM_IRQLVL,    0x14
.equ SIM_UARTIRQ,   0x18
.equ SIM_EDGE,      0x1C            /* W: 1-cycle pulse on irq_edge[31:1]; R: pulses */
.equ SIM_EDGELVL,   0x20            /* W: level of irq_edge[31:1] */
.equ SIM_EDGESCHED, 0x24            /* W: pulse after <value> cycles; R: its cycle */
.equ SIM_EDGEMASK,  0x28            /* W: irq_edge mask of the scheduled pulse */
.equ CLINT_BASE,    0xF0010000
.equ MTIMECMP,      0xF0014000      /* hart 0, lo at +0, hi at +4 */
.equ MTIME,         0xF001BFF8      /* lo at +0, hi at +4 */
.equ PLIC_BASE,     0xF0C00000
.equ PLIC_PENDING,  0xF0C01000
.equ PLIC_EN0,      0xF0C02000      /* context 0 = M */
.equ PLIC_EN1,      0xF0C02080      /* context 1 = S */
.equ PLIC_THR0,     0xF0E00000
.equ PLIC_CLAIM0,   0xF0E00004
.equ PLIC_THR1,     0xF0E01000
.equ PLIC_CLAIM1,   0xF0E01004

.equ MIP_SSIP, (1 << 1)
.equ MIP_STIP, (1 << 5)
.equ MIP_MTIP, (1 << 7)
.equ MIP_SEIP, (1 << 9)
.equ MIP_MEIP, (1 << 11)

/* PRINT "text": clobbers a0, a1, t0, t1, ra */
.macro PRINT str
    .pushsection .rodata
99: .asciz "\str"
    .popsection
    la      a0, 99b
    jal     puts
.endm

/* RESULT "name", reg: prints "name PASS\r\n" if reg == 0, else
 * "name FAIL\r\n" and increments s11 */
.macro RESULT name, reg
    .pushsection .rodata
98: .asciz "\name"
    .popsection
    mv      a5, \reg
    la      a0, 98b
    jal     puts
    bnez    a5, 97f
    PRINT   " PASS\r\n"
    j       96f
97: PRINT   " FAIL\r\n"
    addi    s11, s11, 1
96:
.endm

/* Busy wait \n cycles (testbench cycle counter): clobbers t0-t2 */
.macro WAIT n
    li      t0, SIMCTL
    lw      t1, SIM_CYCLE(t0)
    li      t2, \n
    add     t2, t2, t1
95: lw      t1, SIM_CYCLE(t0)
    blt     t1, t2, 95b
.endm

.macro DEF_HELPERS
/* putc(a0): clobbers t0 */
putc:
    li      t0, SIMCTL
    sw      a0, SIM_PUTC(t0)
    ret
/* puts(a0): clobbers a0, a1, t0, t1 */
puts:
    mv      a1, a0
    mv      t1, ra
1:  lbu     a0, 0(a1)
    beqz    a0, 2f
    jal     putc
    addi    a1, a1, 1
    j       1b
2:  mv      ra, t1
    ret
/* puthex(a0): clobbers a0-a2, t0-t3 */
puthex:
    mv      a2, a0
    mv      t3, ra
    li      a0, '0'
    jal     putc
    li      a0, 'x'
    jal     putc
    li      a1, 28
3:  srl     a0, a2, a1
    andi    a0, a0, 15
    addi    a0, a0, '0'
    li      t1, '9'
    ble     a0, t1, 4f
    addi    a0, a0, 'a' - '0' - 10
4:  jal     putc
    addi    a1, a1, -4
    bgez    a1, 3b
    mv      ra, t3
    ret
/* rdtime_lo -> a0 (mtime low word, 1 tick per cycle) */
rdmtime:
    li      a0, MTIME
    lw      a0, 0(a0)
    ret
/* set_mtimecmp(a0 = lo, a1 = hi): glitch-free 64-bit update */
set_mtimecmp:
    li      t0, MTIMECMP
    li      t1, -1
    sw      t1, 4(t0)
    sw      a0, 0(t0)
    sw      a1, 4(t0)
    ret
/* finish(a0 = exit code) */
finish:
    li      t0, SIMCTL
    sw      a0, SIM_FINISH(t0)
5:  j       5b
.endm
