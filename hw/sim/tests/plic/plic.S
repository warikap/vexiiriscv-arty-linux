/*
 * PLIC test for VexiiRiscv (step E2.3), runs from the boot ROM.
 *
 * Source 1 = irq[1] = AXI UART16550 interrupt (level; testbench +uart16550,
 * registers at 0x9200_1000 + 4 * index). RX trigger level 1 byte.
 * (The UART-Lite variant of this test is tests/plic_lite/plic_lite.S.)
 * Source 2 = irq[2], a level line driven by the testbench (simctl +0x14).
 * PLIC @ 0xF0C0_0000: priority 4*id, pending +0x1000, enable +0x2000 +
 * 0x80*ctx, threshold +0x200000 + 0x1000*ctx, claim/complete +4.
 * Context 0 = M (MEIP), context 1 = S (SEIP).
 * UART RX bytes are injected through the testbench (simctl +0x10); the
 * console uses simctl, never the UART TX.
 *
 * Tests (each prints "P<x> ... PASS|FAIL"):
 *   PA  UART RX byte -> irq[1] -> MEIP -> M trap (mcause 0x8000000B),
 *       claim = 1, byte read in the handler, complete
 *   PB  MIE = 0: MEIP visible in mip and the pending bit in the PLIC;
 *       claim = 1 clears the pending bit; complete -> MEIP = 0
 *   PC  threshold 1 >= priority 1 masks the source (no MEIP, still pending);
 *       threshold 0 -> trap
 *   PD  enable bit 0 masks the source; enable -> trap
 *   PE  priority: source 2 (prio 3) and source 1 (prio 1) pending ->
 *       claims return 2, then 1, then 0 (nothing left)
 *   PF  context 1 (S): SEIP in mip (MEIP = 0), claim/complete through
 *       context 1; with mideleg.SEI an S-mode trap (scause 0x80000009)
 *   PG  a byte that arrives between claim and complete of the same source
 *       (gateway waiting for completion): the level is still high at the
 *       completion, so the source is pending again and MEIP is set
 *   PH  THRE interrupt: IER.ETBEI with an empty TX FIFO -> source 1 pending,
 *       IIR = 0xC2, reading IIR clears it (IIR = 0xC1), no MEIP after complete
 * Exit code = number of failed tests.
 *
 * t4-t6 belong to the trap handlers; s11 counts failures.
 */
#include "../soc.inc"

.equ U16_BASE, 0x92001000           /* AXI UART16550 registers, stride 4 */
.equ U16_RBR,  0x00                 /* RBR / THR / DLL */
.equ U16_IER,  0x04                 /* IER / DLM */
.equ U16_IIR,  0x08                 /* IIR / FCR */
.equ U16_LCR,  0x0C
.equ U16_LSR,  0x14

    .section .text.start, "ax"
    .globl _start
_start:
    la      t0, mtrap
    csrw    mtvec, t0
    la      t0, strap
    csrw    stvec, t0
    csrw    mie, zero
    csrw    mstatus, zero
    csrw    mideleg, zero
    csrw    medeleg, zero
    la      sp, _stack_top
    li      s11, 0
    PRINT   "\r\nVexiiRiscv PLIC test\r\n"

    /* UART16550: 8N1, divisor 11, FIFOs on and reset, RX data irq */
    li      t0, U16_BASE
    li      t1, 0x83
    sw      t1, U16_LCR(t0)
    li      t1, 11
    sw      t1, U16_RBR(t0)         /* DLL */
    sw      zero, U16_IER(t0)       /* DLM */
    li      t1, 0x03
    sw      t1, U16_LCR(t0)
    li      t1, 0x07
    sw      t1, U16_IIR(t0)         /* FCR */
    li      t1, 0x01
    sw      t1, U16_IER(t0)         /* ERBFI */
    lw      t1, U16_LSR(t0)
    /* PLIC: priority 1 = 1, 2 = 3; thresholds 0; context 1 disabled */
    li      t0, PLIC_BASE
    li      t1, 1
    sw      t1, 4(t0)
    li      t1, 3
    sw      t1, 8(t0)
    lw      s0, 8(t0)               /* read back (priority width) */
    li      t0, PLIC_THR0
    sw      zero, 0(t0)
    li      t0, PLIC_THR1
    sw      zero, 0(t0)
    li      t0, PLIC_EN1
    sw      zero, 0(t0)
    li      t0, PLIC_EN0
    li      t1, (1 << 1)
    sw      t1, 0(t0)
    PRINT   "priority[2] read back="
    mv      a0, s0
    jal     puthex
    PRINT   "\r\n"

/* ---- PA: RX byte -> M trap ------------------------------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    csrsi   mstatus, 8
    li      a0, 'A'
    jal     inject
    jal     wait_irq
    csrci   mstatus, 8
    PRINT   "PA RX irq: mcause="
    lw      a0, irq_cause
    jal     puthex
    PRINT   " claim="
    lw      a0, irq_id
    jal     puthex
    PRINT   " byte="
    lw      a0, irq_byte
    jal     puthex
    PRINT   " latency="
    lw      a0, irq_lat
    jal     puthex
    li      s5, 0
    lw      t0, irq_count
    addi    t0, t0, -1
    or      s5, s5, t0
    lw      t0, irq_cause
    li      t1, 0x8000000B
    sub     t0, t0, t1
    or      s5, s5, t0
    lw      t0, irq_id
    addi    t0, t0, -1
    or      s5, s5, t0
    lw      t0, irq_byte
    addi    t0, t0, -'A'
    or      s5, s5, t0
    RESULT  "", s5

/* ---- PB: polling, MEIP and pending bit -------------------------------- */
    jal     clear_state             /* mie = 0, MIE = 0 */
    li      t0, MIP_MEIP
    csrw    mie, t0
    li      a0, 'B'
    jal     inject
    WAIT    300
    csrr    s1, mip
    li      t0, PLIC_PENDING
    lw      s2, 0(t0)
    li      t0, PLIC_CLAIM0
    lw      s3, 0(t0)               /* claim */
    li      t0, PLIC_PENDING
    lw      s4, 0(t0)
    li      t0, U16_BASE
    lw      s6, U16_RBR(t0)
    li      t0, PLIC_CLAIM0
    sw      s3, 0(t0)               /* complete */
    WAIT    100
    csrr    s7, mip
    PRINT   "PB poll: mip="
    mv      a0, s1
    jal     puthex
    PRINT   " pending="
    mv      a0, s2
    jal     puthex
    PRINT   " claim="
    mv      a0, s3
    jal     puthex
    PRINT   " pending after claim="
    mv      a0, s4
    jal     puthex
    PRINT   " byte="
    mv      a0, s6
    jal     puthex
    PRINT   " mip after complete="
    mv      a0, s7
    jal     puthex
    li      s5, 0
    li      t1, MIP_MEIP
    and     t0, s1, t1
    xor     t0, t0, t1
    or      s5, s5, t0              /* MEIP set */
    andi    t0, s2, 2
    xori    t0, t0, 2
    or      s5, s5, t0              /* pending[1] set */
    addi    t0, s3, -1
    or      s5, s5, t0              /* claim = 1 */
    andi    t0, s4, 2
    or      s5, s5, t0              /* pending[1] cleared by the claim */
    addi    t0, s6, -'B'
    or      s5, s5, t0
    and     t0, s7, t1
    or      s5, s5, t0              /* MEIP cleared */
    lw      t0, irq_count
    or      s5, s5, t0              /* no trap with MIE = 0 */
    RESULT  "", s5

/* ---- PC: threshold ------------------------------------------------------ */
    jal     clear_state
    li      t0, PLIC_THR0
    li      t1, 1
    sw      t1, 0(t0)
    li      t0, MIP_MEIP
    csrw    mie, t0
    csrsi   mstatus, 8
    li      a0, 'C'
    jal     inject
    WAIT    2000
    lw      s2, irq_count
    csrr    s1, mip
    li      t0, PLIC_PENDING
    lw      s3, 0(t0)
    li      t0, PLIC_THR0
    sw      zero, 0(t0)
    jal     wait_irq
    csrci   mstatus, 8
    PRINT   "PC threshold=1: irq_count="
    mv      a0, s2
    jal     puthex
    PRINT   " mip="
    mv      a0, s1
    jal     puthex
    PRINT   " pending="
    mv      a0, s3
    jal     puthex
    PRINT   ", threshold=0: claim="
    lw      a0, irq_id
    jal     puthex
    PRINT   " byte="
    lw      a0, irq_byte
    jal     puthex
    mv      s5, s2
    li      t1, MIP_MEIP
    and     t0, s1, t1
    or      s5, s5, t0
    andi    t0, s3, 2
    xori    t0, t0, 2
    or      s5, s5, t0
    lw      t0, irq_count
    addi    t0, t0, -1
    or      s5, s5, t0
    lw      t0, irq_id
    addi    t0, t0, -1
    or      s5, s5, t0
    lw      t0, irq_byte
    addi    t0, t0, -'C'
    or      s5, s5, t0
    RESULT  "", s5

/* ---- PD: enable ---------------------------------------------------------- */
    jal     clear_state
    li      t0, PLIC_EN0
    sw      zero, 0(t0)
    li      t0, MIP_MEIP
    csrw    mie, t0
    csrsi   mstatus, 8
    li      a0, 'D'
    jal     inject
    WAIT    2000
    lw      s2, irq_count
    csrr    s1, mip
    li      t0, PLIC_PENDING
    lw      s3, 0(t0)
    li      t0, PLIC_EN0
    li      t1, (1 << 1)
    sw      t1, 0(t0)
    jal     wait_irq
    csrci   mstatus, 8
    PRINT   "PD enable=0: irq_count="
    mv      a0, s2
    jal     puthex
    PRINT   " mip="
    mv      a0, s1
    jal     puthex
    PRINT   " pending="
    mv      a0, s3
    jal     puthex
    PRINT   ", enable=1: claim="
    lw      a0, irq_id
    jal     puthex
    PRINT   " byte="
    lw      a0, irq_byte
    jal     puthex
    mv      s5, s2
    li      t1, MIP_MEIP
    and     t0, s1, t1
    or      s5, s5, t0
    andi    t0, s3, 2
    xori    t0, t0, 2
    or      s5, s5, t0
    lw      t0, irq_id
    addi    t0, t0, -1
    or      s5, s5, t0
    lw      t0, irq_byte
    addi    t0, t0, -'D'
    or      s5, s5, t0
    RESULT  "", s5

/* ---- PE: priority --------------------------------------------------------- */
    jal     clear_state             /* polling */
    li      t0, PLIC_EN0
    li      t1, (1 << 1) | (1 << 2)
    sw      t1, 0(t0)
    li      a0, 'E'
    jal     inject
    li      t0, SIMCTL
    li      t1, (1 << 2)
    sw      t1, SIM_IRQLVL(t0)      /* irq[2] high */
    WAIT    300
    li      t0, PLIC_PENDING
    lw      s1, 0(t0)
    li      t0, PLIC_CLAIM0
    lw      s2, 0(t0)               /* expect 2 */
    li      t1, SIMCTL
    sw      zero, SIM_IRQLVL(t1)    /* source 2 serviced: drop the level */
    WAIT    20
    li      t0, PLIC_CLAIM0
    sw      s2, 0(t0)               /* complete 2 */
    lw      s3, 0(t0)               /* expect 1 */
    li      t1, U16_BASE
    lw      s6, U16_RBR(t1)
    sw      s3, 0(t0)               /* complete 1 */
    WAIT    100
    li      t0, PLIC_CLAIM0
    lw      s4, 0(t0)               /* expect 0 */
    csrr    s7, mip
    PRINT   "PE priority: pending="
    mv      a0, s1
    jal     puthex
    PRINT   " claims="
    mv      a0, s2
    jal     puthex
    PRINT   ","
    mv      a0, s3
    jal     puthex
    PRINT   ","
    mv      a0, s4
    jal     puthex
    PRINT   " byte="
    mv      a0, s6
    jal     puthex
    li      s5, 0
    andi    t0, s1, 6
    xori    t0, t0, 6
    or      s5, s5, t0
    addi    t0, s2, -2
    or      s5, s5, t0
    addi    t0, s3, -1
    or      s5, s5, t0
    or      s5, s5, s4
    addi    t0, s6, -'E'
    or      s5, s5, t0
    li      t1, MIP_MEIP
    and     t0, s7, t1
    or      s5, s5, t0
    RESULT  "", s5
    li      t0, PLIC_EN0
    li      t1, (1 << 1)
    sw      t1, 0(t0)

/* ---- PF: context 1 (S) ------------------------------------------------------ */
    jal     clear_state
    li      t0, PLIC_EN0
    sw      zero, 0(t0)
    li      t0, PLIC_EN1
    li      t1, (1 << 1)
    sw      t1, 0(t0)
    li      a0, 'F'
    jal     inject
    WAIT    300
    csrr    s1, mip
    li      t0, PLIC_CLAIM1
    lw      s2, 0(t0)
    li      t1, U16_BASE
    lw      s6, U16_RBR(t1)
    sw      s2, 0(t0)
    WAIT    100
    csrr    s3, mip
    /* S-mode trap through mideleg.SEI */
    li      t0, MIP_SEIP
    csrw    mideleg, t0
    csrw    mie, t0                 /* SEIE */
    la      t0, pf_resume
    la      t1, resume_m
    sw      t0, 0(t1)
    li      t0, (3 << 11)
    csrc    mstatus, t0
    li      t0, (1 << 11) | (1 << 1) /* MPP = S, SIE = 1 */
    csrs    mstatus, t0
    la      t0, s_code
    csrw    mepc, t0
    mret
pf_resume:
    csrw    mideleg, zero
    csrw    mie, zero
    PRINT   "PF S context: mip="
    mv      a0, s1
    jal     puthex
    PRINT   " claim1="
    mv      a0, s2
    jal     puthex
    PRINT   " byte="
    mv      a0, s6
    jal     puthex
    PRINT   " mip after complete="
    mv      a0, s3
    jal     puthex
    PRINT   ", S trap: scause="
    lw      a0, s_cause
    jal     puthex
    PRINT   " claim="
    lw      a0, s_id
    jal     puthex
    PRINT   " byte="
    lw      a0, s_byte
    jal     puthex
    li      s5, 0
    li      t1, MIP_SEIP | MIP_MEIP
    and     t0, s1, t1
    li      t1, MIP_SEIP
    xor     t0, t0, t1
    or      s5, s5, t0              /* SEIP = 1, MEIP = 0 */
    addi    t0, s2, -1
    or      s5, s5, t0
    addi    t0, s6, -'F'
    or      s5, s5, t0
    li      t1, MIP_SEIP
    and     t0, s3, t1
    or      s5, s5, t0              /* SEIP cleared */
    lw      t0, s_cause
    li      t1, 0x80000009
    sub     t0, t0, t1
    or      s5, s5, t0
    lw      t0, s_id
    addi    t0, t0, -1
    or      s5, s5, t0
    lw      t0, s_byte
    addi    t0, t0, -'G'
    or      s5, s5, t0
    lw      t0, irq_count
    or      s5, s5, t0              /* no M trap */
    RESULT  "", s5
    li      t0, PLIC_EN1
    sw      zero, 0(t0)
    li      t0, PLIC_EN0
    li      t1, (1 << 1)
    sw      t1, 0(t0)

/* ---- PG: byte between claim and complete (level source) ------------ */
    jal     clear_state             /* polling */
    li      a0, 'H'
    jal     inject
    WAIT    300
    li      t0, PLIC_CLAIM0
    lw      s2, 0(t0)               /* claim 1, gateway waits for completion */
    li      t1, U16_BASE
    lw      s6, U16_RBR(t1)         /* FIFO empty, irq low */
    li      a0, 'I'
    jal     inject                  /* irq high again while waiting */
    WAIT    300
    li      t0, PLIC_CLAIM0
    sw      s2, 0(t0)               /* complete */
    WAIT    300
    csrr    s1, mip
    li      t0, PLIC_PENDING
    lw      s3, 0(t0)
    li      t0, PLIC_CLAIM0
    lw      s4, 0(t0)               /* claim again: 1 */
    li      t1, U16_BASE
    lw      s7, U16_RBR(t1)
    sw      s4, 0(t0)
    WAIT    100
    csrr    s8, mip
    PRINT   "PG level during claim..complete: mip="
    mv      a0, s1
    jal     puthex
    PRINT   " pending="
    mv      a0, s3
    jal     puthex
    PRINT   " claim="
    mv      a0, s4
    jal     puthex
    PRINT   " byte="
    mv      a0, s7
    jal     puthex
    PRINT   " mip at the end="
    mv      a0, s8
    jal     puthex
    li      s5, 0
    addi    t0, s2, -1
    or      s5, s5, t0
    addi    t0, s6, -'H'
    or      s5, s5, t0
    li      t1, MIP_MEIP
    and     t0, s1, t1
    xor     t0, t0, t1
    or      s5, s5, t0              /* MEIP set again after the complete */
    andi    t0, s3, 2
    xori    t0, t0, 2
    or      s5, s5, t0
    addi    t0, s4, -1
    or      s5, s5, t0
    addi    t0, s7, -'I'
    or      s5, s5, t0
    and     t0, s8, t1
    or      s5, s5, t0              /* and clear at the end */
    RESULT  "", s5

/* ---- PH: THRE interrupt ------------------------------------------------ */
    jal     clear_state             /* polling */
    li      t0, U16_BASE
    li      t1, 0x02
    sw      t1, U16_IER(t0)         /* ETBEI only, TX FIFO empty */
    WAIT    300
    csrr    s1, mip
    li      t0, PLIC_CLAIM0
    lw      s2, 0(t0)
    li      t1, U16_BASE
    lw      s3, U16_IIR(t1)         /* 0xC2, clears THRE */
    lw      s4, U16_IIR(t1)         /* 0xC1 */
    sw      s2, 0(t0)
    WAIT    300
    csrr    s6, mip
    li      t0, PLIC_PENDING
    lw      s7, 0(t0)
    li      t0, U16_BASE
    li      t1, 0x01
    sw      t1, U16_IER(t0)         /* back to ERBFI */
    PRINT   "PH THRE: mip="
    mv      a0, s1
    jal     puthex
    PRINT   " claim="
    mv      a0, s2
    jal     puthex
    PRINT   " IIR="
    mv      a0, s3
    jal     puthex
    PRINT   ","
    mv      a0, s4
    jal     puthex
    PRINT   " after complete mip="
    mv      a0, s6
    jal     puthex
    PRINT   " pending="
    mv      a0, s7
    jal     puthex
    li      s5, 0
    li      t1, MIP_MEIP
    and     t0, s1, t1
    xor     t0, t0, t1
    or      s5, s5, t0
    addi    t0, s2, -1
    or      s5, s5, t0
    addi    t0, s3, -0xC2
    or      s5, s5, t0
    addi    t0, s4, -0xC1
    or      s5, s5, t0
    and     t0, s6, t1
    or      s5, s5, t0
    andi    t0, s7, 2
    or      s5, s5, t0
    RESULT  "", s5

/* ---- end ------------------------------------------------------------------ */
    PRINT   "UART irq rising edges: "
    li      t0, SIMCTL
    lw      a0, SIM_UARTIRQ(t0)
    jal     puthex
    PRINT   "\r\nfailed tests: "
    mv      a0, s11
    jal     puthex
    PRINT   "\r\n"
    beqz    s11, 1f
    PRINT   "PLIC FAIL\r\n"
    j       2f
1:  PRINT   "PLIC PASS\r\n"
2:  mv      a0, s11
    j       finish

/* S-mode part of PF: inject a byte, wait for the delegated SEI trap */
s_code:
    li      t0, SIMCTL
    li      t1, 'G'
    sw      t1, SIM_RXBYTE(t0)
    li      t0, 0
1:  lw      t1, s_count
    bnez    t1, 2f
    addi    t0, t0, 1
    li      t1, 100000
    blt     t0, t1, 1b
2:  li      a7, 1
    ecall
3:  j       3b

/* inject(a0): push a byte into the UART RX FIFO, remember the cycle */
inject:
    li      t0, SIMCTL
    lw      t1, SIM_CYCLE(t0)
    la      t2, inj_cycle
    sw      t1, 0(t2)
    sw      a0, SIM_RXBYTE(t0)
    ret

/* wait_irq: wait up to ~20000 cycles for irq_count != 0 */
wait_irq:
    li      t0, SIMCTL
    lw      t2, SIM_CYCLE(t0)
    li      t1, 20000
    add     t2, t2, t1
1:  lw      t1, irq_count
    bnez    t1, 2f
    lw      t1, SIM_CYCLE(t0)
    blt     t1, t2, 1b
2:  ret

/* clear_state: counters zero, mie = 0, mstatus.MIE = 0 */
clear_state:
    la      t0, irq_count
    sw      zero, 0(t0)
    sw      zero, 4(t0)
    sw      zero, 8(t0)
    sw      zero, 12(t0)
    sw      zero, 16(t0)
    csrw    mie, zero
    csrci   mstatus, 8
    ret

    DEF_HELPERS

/* M-mode trap handler (t4-t6 only) */
    .balign 4
mtrap:
    li      t5, SIMCTL
    lw      t6, SIM_CYCLE(t5)
    csrr    t4, mcause
    bltz    t4, m_irq
    li      t5, 9                   /* ecall from S */
    bne     t4, t5, m_unexpected
    li      t5, (3 << 11)
    csrs    mstatus, t5             /* MPP = M */
    lw      t5, resume_m
    csrw    mepc, t5
    mret
m_irq:
    lw      t5, inj_cycle
    sub     t6, t6, t5
    la      t5, irq_lat
    sw      t6, 0(t5)
    la      t5, irq_cause
    sw      t4, 0(t5)
    li      t5, 0x8000000B
    bne     t4, t5, 2f
    li      t5, PLIC_CLAIM0
    lw      t4, 0(t5)               /* claim */
    la      t6, irq_id
    sw      t4, 0(t6)
    li      t6, 1
    bne     t4, t6, 1f
    li      t6, U16_BASE            /* source 1: read the byte */
    lw      t6, U16_RBR(t6)
    la      t5, irq_byte
    sw      t6, 0(t5)
    li      t5, PLIC_CLAIM0
1:  sw      t4, 0(t5)               /* complete */
    la      t5, irq_count
    lw      t6, 0(t5)
    addi    t6, t6, 1
    sw      t6, 0(t5)
    mret
2:  csrw    mie, zero               /* unexpected interrupt */
    la      t5, irq_count
    lw      t6, 0(t5)
    addi    t6, t6, 100
    sw      t6, 0(t5)
    mret
m_unexpected:
    li      t5, SIMCTL
    sw      t4, SIM_VALUE(t5)
    csrr    t4, mepc
    sw      t4, SIM_VALUE(t5)
    PRINT   "TRAP unexpected exception\r\n"
    li      a0, 0xFF
    j       finish

/* S-mode trap handler: claim/complete through context 1 */
    .balign 4
strap:
    csrr    t4, scause
    la      t5, s_cause
    sw      t4, 0(t5)
    li      t5, PLIC_CLAIM1
    lw      t4, 0(t5)
    la      t6, s_id
    sw      t4, 0(t6)
    li      t6, U16_BASE
    lw      t6, U16_RBR(t6)
    la      t5, s_byte
    sw      t6, 0(t5)
    li      t5, PLIC_CLAIM1
    sw      t4, 0(t5)
    la      t5, s_count
    lw      t6, 0(t5)
    addi    t6, t6, 1
    sw      t6, 0(t5)
    sret

    .section .bss
    .balign 4
irq_count:  .word 0
irq_cause:  .word 0
irq_id:     .word 0
irq_byte:   .word 0
irq_lat:    .word 0
inj_cycle:  .word 0
s_count:    .word 0
s_cause:    .word 0
s_id:       .word 0
s_byte:     .word 0
resume_m:   .word 0
