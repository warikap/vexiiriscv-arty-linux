/*
 * CLINT timer test for VexiiRiscv (step E2.3), runs from the boot ROM.
 *
 * CLINT @ 0xF001_0000: mtime 64-bit at +0xBFF8 (1 tick per cycle),
 * mtimecmp hart 0 at +0x4000. MTIP = (mtime >= mtimecmp), level.
 *
 * Tests (each prints "T<x> ... PASS|FAIL"):
 *   TA  future deadline, polling with mstatus.MIE = 0: MTIP is 0 right
 *       after the write, becomes 1 at the deadline, no trap is taken
 *   TB  future deadline with mie.MTIE + mstatus.MIE: M-mode trap with
 *       mcause 0x80000007, not before and at most LAT_MAX after the deadline
 *   TB2 the handler moves mtimecmp to the far future: MTIP clears, no
 *       second interrupt
 *   TC  deadline in the past: trap at most LAT_MAX after the write
 *   TD  64-bit compare: mtimecmp hi = 1 (lo in the past) does not fire,
 *       then hi = 0 fires immediately
 *   TE  mie.MTIE = 0, MIE = 1, past deadline: MTIP set in mip, no trap;
 *       setting mie.MTIE then traps immediately
 *   TF  wfi with MIE = 0 and MTIE = 1 wakes up on the timer (no trap)
 *   TG  M-mode sets mip.STIP (OpenSBI timer path without Sstc), mideleg
 *       STIP: S-mode trap with scause 0x80000005; STIP cleared via ecall
 * Exit code to the testbench = number of failed tests.
 *
 * t4-t6 belong to the trap handlers; s11 counts failures.
 */
#include "../soc.inc"

.equ LAT_MAX, 100                    /* accepted latency: store/deadline -> mtime read in the handler */
.equ LAT_COLD, 256                   /* same, including I$ refills from the ROM */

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
    PRINT   "\r\nVexiiRiscv CLINT timer test\r\nreset: mip="
    csrr    a0, mip
    jal     puthex
    PRINT   " mtimecmp hi="
    li      s0, MTIMECMP
    lw      a0, 4(s0)
    jal     puthex
    PRINT   " lo="
    lw      a0, 0(s0)
    jal     puthex
    PRINT   "\r\n"

/* ---- TA: future deadline, polling ---------------------------------- */
    jal     clear_state
    csrci   mstatus, 8              /* mstatus.MIE = 0 */
    li      t0, MIP_MTIP
    csrw    mie, t0                 /* MTIE */
    jal     rdmtime
    li      t0, 3000
    add     s1, a0, t0
    mv      a0, s1
    li      a1, 0
    jal     set_mtimecmp
    csrr    s2, mip                 /* right after the write */
    li      s5, 0
1:  csrr    t0, mip
    andi    t0, t0, MIP_MTIP
    bnez    t0, 2f
    jal     rdmtime
    sub     t0, a0, s1
    li      t1, 20000
    blt     t0, t1, 1b
    li      s5, 1                   /* never set */
2:  jal     rdmtime
    sub     s3, a0, s1              /* seen at deadline + s3 */
    PRINT   "TA future (poll): MTIP seen at deadline+"
    mv      a0, s3
    jal     puthex
    andi    t0, s2, MIP_MTIP
    or      s5, s5, t0              /* MTIP must be 0 right after the write */
    bltz    s3, 3f                  /* before the deadline */
    li      t0, LAT_MAX
    bgeu    s3, t0, 3f
    j       4f
3:  li      s5, 1
4:  lw      t0, irq_count
    or      s5, s5, t0              /* no trap with mstatus.MIE = 0 */
    RESULT  "", s5

/* ---- TB: future deadline, trap -------------------------------------- */
    jal     clear_state
    li      t0, MIP_MTIP
    csrw    mie, t0
    csrsi   mstatus, 8
    jal     rdmtime
    li      t0, 3000
    add     s1, a0, t0
    mv      a0, s1
    li      a1, 0
    jal     set_mtimecmp
    li      s5, 0
1:  lw      t0, irq_count
    bnez    t0, 2f
    jal     rdmtime
    sub     t0, a0, s1
    li      t1, 20000
    blt     t0, t1, 1b
    li      s5, 1
2:  lw      s2, irq_time
    sub     s2, s2, s1
    PRINT   "TB future (trap): mcause="
    lw      a0, irq_cause
    jal     puthex
    PRINT   " at deadline+"
    mv      a0, s2
    jal     puthex
    lw      t0, irq_cause
    li      t1, 0x80000007
    beq     t0, t1, 3f
    li      s5, 1
3:  bltz    s2, 4f
    li      t0, LAT_MAX
    bltu    s2, t0, 5f
4:  li      s5, 1
5:  RESULT  "", s5

/* ---- TB2: no re-fire after the handler moved mtimecmp --------------- */
    WAIT    10000
    lw      s2, irq_count
    csrr    s3, mip
    PRINT   "TB2 no re-fire: irq_count="
    mv      a0, s2
    jal     puthex
    PRINT   " mip="
    mv      a0, s3
    jal     puthex
    addi    s5, s2, -1
    andi    t0, s3, MIP_MTIP
    or      s5, s5, t0
    RESULT  "", s5

/* ---- TC: deadline in the past --------------------------------------- */
/* Run twice: the first pass also pays I$ refills of this code from the  */
/* ROM over AXI-Lite (reported, limit LAT_COLD); the second pass runs    */
/* from a warm I$ and must meet LAT_MAX.                                 */
    li      s6, 0
tc_pass:
    jal     clear_state
    li      t0, MIP_MTIP
    csrw    mie, t0
    li      s0, MTIMECMP
    sw      zero, 4(s0)             /* hi = 0, lo = 0xFFFFFFFF: still future */
    jal     rdmtime
    li      t0, 1000
    sub     s1, a0, t0
    jal     rdmtime
    mv      s4, a0                  /* time just before the write */
    sw      s1, 0(s0)               /* lo in the past: the only write that matters */
    li      s5, 0
1:  lw      t0, irq_count
    bnez    t0, 2f
    jal     rdmtime
    sub     t0, a0, s4
    li      t1, 20000
    blt     t0, t1, 1b
    li      s5, 1
2:  lw      t0, irq_time
    sub     t0, t0, s4
    la      t1, tc_lat
    slli    t2, s6, 2
    add     t1, t1, t2
    sw      t0, 0(t1)
    lw      t0, irq_cause
    li      t1, 0x80000007
    beq     t0, t1, 3f
    li      s5, 1
3:  la      t1, tc_fail
    lw      t0, 0(t1)
    or      t0, t0, s5
    sw      t0, 0(t1)
    addi    s6, s6, 1
    li      t0, 2
    blt     s6, t0, tc_pass
    PRINT   "TC past: trap at write+"
    lw      a0, tc_lat
    jal     puthex
    PRINT   " (cold I$), write+"
    lw      a0, tc_lat + 4
    jal     puthex
    PRINT   " (warm)"
    lw      s5, tc_fail
    lw      t0, tc_lat
    li      t1, LAT_COLD
    bltu    t0, t1, 4f
    li      s5, 1
4:  lw      t0, tc_lat + 4
    li      t1, LAT_MAX
    bltu    t0, t1, 5f
    li      s5, 1
5:  RESULT  "", s5

/* ---- TD: 64-bit compare ---------------------------------------------- */
    jal     clear_state
    li      t0, MIP_MTIP
    csrw    mie, t0
    jal     rdmtime
    li      t0, 1000
    sub     a0, a0, t0              /* lo in the past */
    mv      s1, a0
    li      a1, 1                   /* hi = 1: ~53 s in the future */
    jal     set_mtimecmp
    WAIT    5000
    lw      s2, irq_count
    csrr    s3, mip
    li      t0, MTIMECMP
    sw      zero, 4(t0)             /* hi = 0 -> past */
    li      s5, 0
1:  lw      t0, irq_count
    bnez    t0, 2f
    WAIT    100
    li      t1, 1
    add     s5, s5, t1
    li      t1, 50
    blt     s5, t1, 1b
2:  PRINT   "TD 64-bit: hi=1 irq_count="
    mv      a0, s2
    jal     puthex
    PRINT   " mip="
    mv      a0, s3
    jal     puthex
    PRINT   ", hi=0 irq_count="
    lw      a0, irq_count
    jal     puthex
    andi    t0, s3, MIP_MTIP
    or      s5, s2, t0
    lw      t0, irq_count
    addi    t0, t0, -1
    or      s5, s5, t0
    RESULT  "", s5

/* ---- TE: MTIP pending with MTIE = 0, then MTIE = 1 ------------------- */
    jal     clear_state             /* leaves MIE = 1 */
    csrw    mie, zero
    jal     rdmtime
    addi    a0, a0, -100
    li      a1, 0
    jal     set_mtimecmp
    WAIT    2000
    csrr    s3, mip
    lw      s2, irq_count
    li      t0, MIP_MTIP
    csrs    mie, t0
    WAIT    200
    lw      s4, irq_count
    PRINT   "TE MTIE=0: mip="
    mv      a0, s3
    jal     puthex
    PRINT   " irq_count="
    mv      a0, s2
    jal     puthex
    PRINT   ", after MTIE=1 irq_count="
    mv      a0, s4
    jal     puthex
    andi    t0, s3, MIP_MTIP
    xori    s5, t0, MIP_MTIP        /* must be set */
    or      s5, s5, s2              /* no trap before MTIE */
    addi    t0, s4, -1
    or      s5, s5, t0              /* exactly one trap after */
    RESULT  "", s5

/* ---- TF: wfi wakes up on MTIP with MIE = 0 --------------------------- */
    jal     clear_state
    csrci   mstatus, 8
    li      t0, MIP_MTIP
    csrw    mie, t0
    jal     rdmtime
    li      t0, 4000
    add     s1, a0, t0
    mv      a0, s1
    li      a1, 0
    jal     set_mtimecmp
    wfi
    jal     rdmtime
    sub     s2, a0, s1
    csrr    s3, mip
    PRINT   "TF wfi: woke up at deadline+"
    mv      a0, s2
    jal     puthex
    li      s5, 0
    andi    t0, s3, MIP_MTIP
    bnez    t0, 1f
    li      s5, 1
1:  bltz    s2, 2f                  /* woke up early: wfi as nop is legal, */
    j       3f                      /* but report it as a FAIL here */
2:  li      s5, 1
3:  lw      t0, irq_count
    or      s5, s5, t0
    RESULT  "", s5
    li      a0, -1
    li      a1, -1
    jal     set_mtimecmp

/* ---- TG: STIP from M-mode delegated to S-mode ------------------------ */
    jal     clear_state
    csrci   mstatus, 8
    csrw    mie, zero
    li      t0, MIP_STIP
    csrs    mip, t0
    csrr    s2, mip                 /* STIP must be writable by M */
    csrc    mip, t0
    csrr    s3, mip
    li      t0, MIP_STIP
    csrw    mideleg, t0
    csrw    mie, t0                 /* STIE */
    csrs    mip, t0                 /* pending for S */
    la      t0, tg_resume
    la      t1, resume_m
    sw      t0, 0(t1)
    li      t0, (3 << 11)
    csrc    mstatus, t0
    li      t0, (1 << 11) | (1 << 1) /* MPP = S, SIE = 1 */
    csrs    mstatus, t0
    la      t0, s_code
    csrw    mepc, t0
    mret
tg_resume:
    csrw    mideleg, zero
    csrw    mie, zero
    PRINT   "TG STIP: mip after set="
    mv      a0, s2
    jal     puthex
    PRINT   " after clear="
    mv      a0, s3
    jal     puthex
    PRINT   " S traps="
    lw      a0, s_count
    jal     puthex
    PRINT   " scause="
    lw      a0, s_cause
    jal     puthex
    li      s5, 0
    andi    t0, s2, MIP_STIP
    bnez    t0, 1f
    li      s5, 1
1:  andi    t0, s3, MIP_STIP
    or      s5, s5, t0
    lw      t0, s_count
    addi    t0, t0, -1
    or      s5, s5, t0
    lw      t0, s_cause
    li      t1, 0x80000005
    beq     t0, t1, 2f
    li      s5, 1
2:  RESULT  "", s5

/* ---- end ------------------------------------------------------------- */
    PRINT   "failed tests: "
    mv      a0, s11
    jal     puthex
    PRINT   "\r\n"
    beqz    s11, 1f
    PRINT   "TIMER FAIL\r\n"
    j       2f
1:  PRINT   "TIMER PASS\r\n"
2:  mv      a0, s11
    j       finish

/* S-mode part of TG: wait for the delegated STIP trap, then back to M */
s_code:
    li      t0, 0
1:  lw      t1, s_count
    bnez    t1, 2f
    addi    t0, t0, 1
    li      t1, 100000
    blt     t0, t1, 1b
2:  li      a7, 1                   /* ecall 1: return to M at resume_m */
    ecall
3:  j       3b

/* clear_state: mtimecmp far future, MIP_MTIP clear, counters zero,
 * mstatus.MIE = 1 (mie decides) */
clear_state:
    mv      t3, ra
    li      a0, -1
    li      a1, -1
    jal     set_mtimecmp
    la      t0, irq_count
    sw      zero, 0(t0)
    sw      zero, 4(t0)
    sw      zero, 8(t0)
    csrw    mie, zero
    csrsi   mstatus, 8
    mv      ra, t3
    ret

    DEF_HELPERS

/* M-mode trap handler (uses t4-t6 only) */
    .balign 4
mtrap:
    li      t5, MTIME               /* sample mtime first (latency) */
    lw      t6, 0(t5)
    csrr    t4, mcause
    bltz    t4, m_irq
    li      t5, 9                   /* ecall from S */
    bne     t4, t5, m_unexpected
    li      t5, 1
    beq     a7, t5, m_ecall_resume
    li      t5, MIP_STIP            /* ecall 0: clear STIP */
    csrc    mip, t5
    csrr    t5, mepc
    addi    t5, t5, 4
    csrw    mepc, t5
    mret
m_ecall_resume:
    li      t5, (3 << 11)
    csrs    mstatus, t5             /* MPP = M */
    lw      t5, resume_m
    csrw    mepc, t5
    mret
m_irq:
    la      t5, irq_time
    sw      t6, 0(t5)
    la      t5, irq_cause
    sw      t4, 0(t5)
    la      t5, irq_count
    lw      t6, 0(t5)
    addi    t6, t6, 1
    sw      t6, 0(t5)
    li      t5, 0x80000007
    bne     t4, t5, 1f
    li      t5, MTIMECMP            /* deadline -> far future */
    li      t6, -1
    sw      t6, 4(t5)
    mret
1:  csrw    mie, zero               /* unexpected interrupt: mask all */
    mret
m_unexpected:
    li      t5, SIMCTL
    sw      t4, SIM_VALUE(t5)
    csrr    t4, mepc
    sw      t4, SIM_VALUE(t5)
    PRINT   "TRAP unexpected exception\r\n"
    li      a0, 0xFF
    j       finish

/* S-mode trap handler: count, then ecall 0 to clear STIP */
    .balign 4
strap:
    csrr    t4, scause
    la      t5, s_cause
    sw      t4, 0(t5)
    la      t5, s_count
    lw      t6, 0(t5)
    addi    t6, t6, 1
    sw      t6, 0(t5)
    mv      t6, a7
    li      a7, 0
    ecall
    mv      a7, t6
    sret

    .section .bss
    .balign 4
irq_count:  .word 0
irq_cause:  .word 0
irq_time:   .word 0
s_count:    .word 0
s_cause:    .word 0
resume_m:   .word 0
tc_lat:     .word 0, 0
tc_fail:    .word 0
