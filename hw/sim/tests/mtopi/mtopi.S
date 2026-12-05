/*
 * MTOPI (Smaia CSR 0xFB0) test for VexiiRiscv (step E4-VS), runs from the
 * boot ROM window. OpenSBI 1.4 detects Smaia through this CSR and then
 * dispatches every M-mode interrupt with "while ((v = csr_read(mtopi)))".
 * AIA: mtopi = IID << 16 | IPRIO of the highest-priority interrupt that is
 * pending in mip, enabled in mie and not delegated in mideleg (mstatus.MIE
 * does not matter); 0 if none. Default order MEI(11) > MSI(3) > MTI(7) >
 * SEI(9) > SSI(1) > STI(5).
 *
 *   MA  nothing pending: mtopi = 0
 *   MB  MTIP pending, MTIE = 0: 0; MTIE = 1 (MIE = 0): IID 7, IPRIO != 0
 *   MC  MSIP + MTIP pending and enabled: IID 3; MSIP cleared: IID 7
 *   MD  MEIP (PLIC ctx 0, source 2 from the testbench) + MSIP + MTIP: IID 11
 *   ME  mip.SSIP/STIP set, mie.SSIE/STIE: delegated -> 0;
 *       not delegated -> IID 1 (SSI above STI), IID 5 after SSIP cleared
 *   MF  OpenSBI-style handler: MSIP + MTIP pending, one M trap, the handler
 *       loops on mtopi, handles IID 3 (clears MSIP) and IID 7 (clears MTIE)
 *       until mtopi = 0: exactly 1 trap, order 3 then 7, 2 iterations
 *   MG  same with MTIP only, MTIE re-armed 8 times (timer rounds like the
 *       payload): 8 traps, 8 IID 7, no extra trap after mret
 * Exit code = number of failed tests. s11 counts failures, s10/s9/s8 are
 * used by the trap handler (trap count, IID log, iterations).
 */
#include "../soc.inc"

.equ CSR_MTOPI, 0xFB0
.equ MSIP0, 0xF0010000
.equ MIP_MSIP, (1 << 3)

    .section .text.start, "ax"
    .globl _start
_start:
    la      t0, mtrap
    csrw    mtvec, t0
    csrw    mie, zero
    csrw    mstatus, zero
    csrw    mideleg, zero
    csrw    medeleg, zero
    la      sp, _stack_top
    li      s11, 0
    li      a0, -1
    li      a1, -1
    jal     set_mtimecmp
    li      t0, MSIP0
    sw      zero, 0(t0)
    PRINT   "\r\nVexiiRiscv MTOPI test\r\n"

/* ---- MA ------------------------------------------------------------- */
    csrr    s1, CSR_MTOPI
    PRINT   "MA idle: mtopi="
    mv      a0, s1
    jal     puthex
    RESULT  " ->", s1

/* ---- MB ------------------------------------------------------------- */
    li      a0, 0
    li      a1, 0
    jal     set_mtimecmp            /* deadline in the past: MTIP = 1 */
    WAIT    20
    csrr    s1, CSR_MTOPI           /* MTIE = 0 */
    li      t0, MIP_MTIP
    csrw    mie, t0
    csrr    s2, CSR_MTOPI
    PRINT   "MB MTIP: MTIE=0 mtopi="
    mv      a0, s1
    jal     puthex
    PRINT   " MTIE=1 mtopi="
    mv      a0, s2
    jal     puthex
    srli    t0, s2, 16
    addi    t0, t0, -7
    andi    t1, s2, 0xFF
    seqz    t1, t1                  /* IPRIO must be != 0 */
    or      t0, t0, t1
    or      t0, t0, s1
    RESULT  " ->", t0

/* ---- MC ------------------------------------------------------------- */
    li      t0, MIP_MTIP | MIP_MSIP
    csrw    mie, t0
    li      t0, MSIP0
    li      t1, 1
    sw      t1, 0(t0)
    WAIT    20
    csrr    s1, CSR_MTOPI
    li      t0, MSIP0
    sw      zero, 0(t0)
    WAIT    20
    csrr    s2, CSR_MTOPI
    PRINT   "MC MSIP+MTIP: mtopi="
    mv      a0, s1
    jal     puthex
    PRINT   " after MSIP=0: mtopi="
    mv      a0, s2
    jal     puthex
    srli    t0, s1, 16
    addi    t0, t0, -3
    srli    t1, s2, 16
    addi    t1, t1, -7
    or      t0, t0, t1
    RESULT  " ->", t0

/* ---- MD ------------------------------------------------------------- */
    li      t0, PLIC_BASE
    li      t1, 1
    sw      t1, 8(t0)               /* priority of source 2 = 1 */
    li      t0, PLIC_EN0
    li      t1, 4
    sw      t1, 0(t0)               /* ctx 0 enable source 2 */
    li      t0, PLIC_THR0
    sw      zero, 0(t0)
    li      t0, MSIP0
    li      t1, 1
    sw      t1, 0(t0)
    li      t0, SIMCTL
    li      t1, 4
    sw      t1, SIM_IRQLVL(t0)      /* irq[2] = 1 */
    li      t0, MIP_MTIP | MIP_MSIP | MIP_MEIP
    csrw    mie, t0
    WAIT    40
    csrr    s1, CSR_MTOPI
    li      t0, SIMCTL
    sw      zero, SIM_IRQLVL(t0)
    li      t0, PLIC_CLAIM0
    lw      t1, 0(t0)
    sw      t1, 0(t0)               /* claim + complete */
    li      t0, PLIC_EN0
    sw      zero, 0(t0)
    li      t0, MSIP0
    sw      zero, 0(t0)
    WAIT    40
    csrr    s2, CSR_MTOPI
    PRINT   "MD MEIP+MSIP+MTIP: mtopi="
    mv      a0, s1
    jal     puthex
    PRINT   " after MEIP/MSIP cleared: mtopi="
    mv      a0, s2
    jal     puthex
    srli    t0, s1, 16
    addi    t0, t0, -11
    srli    t1, s2, 16
    addi    t1, t1, -7
    or      t0, t0, t1
    RESULT  " ->", t0

/* ---- ME ------------------------------------------------------------- */
    li      a0, -1
    li      a1, -1
    jal     set_mtimecmp            /* MTIP = 0 */
    csrw    mie, zero
    WAIT    20
    li      t0, MIP_SSIP | MIP_STIP
    csrs    mip, t0
    csrw    mie, t0
    csrw    mideleg, t0
    csrr    s1, CSR_MTOPI           /* delegated: 0 */
    csrw    mideleg, zero
    csrr    s2, CSR_MTOPI           /* not delegated: SSI (1) */
    li      t0, MIP_SSIP
    csrc    mip, t0
    csrr    s3, CSR_MTOPI           /* STI (5) */
    li      t0, MIP_STIP
    csrc    mip, t0
    csrr    s4, CSR_MTOPI           /* 0 */
    csrw    mie, zero
    PRINT   "ME SSIP+STIP: delegated mtopi="
    mv      a0, s1
    jal     puthex
    PRINT   " not delegated mtopi="
    mv      a0, s2
    jal     puthex
    PRINT   ","
    mv      a0, s3
    jal     puthex
    PRINT   ","
    mv      a0, s4
    jal     puthex
    srli    t0, s2, 16
    addi    t0, t0, -1
    srli    t1, s3, 16
    addi    t1, t1, -5
    or      t0, t0, t1
    or      t0, t0, s1
    or      t0, t0, s4
    RESULT  " ->", t0

/* ---- MF ------------------------------------------------------------- */
    li      s10, 0
    li      s9, 0
    li      s8, 0
    li      t0, MIP_MTIP | MIP_MSIP
    csrw    mie, t0
    li      t0, MSIP0
    li      t1, 1
    sw      t1, 0(t0)
    li      a0, 0
    li      a1, 0
    jal     set_mtimecmp            /* MTIP = 1 */
    WAIT    20
    csrsi   mstatus, 8              /* MIE = 1: one trap handles both */
    WAIT    200
    csrci   mstatus, 8
    PRINT   "MF MSIP+MTIP loop: traps="
    mv      a0, s10
    jal     puthex
    PRINT   " IIDs="
    mv      a0, s9
    jal     puthex
    PRINT   " iterations="
    mv      a0, s8
    jal     puthex
    addi    t0, s10, -1
    li      t1, 0x37                /* IID log: 3 then 7 */
    sub     t1, s9, t1
    or      t0, t0, t1
    addi    t1, s8, -2
    or      t0, t0, t1
    RESULT  " ->", t0

/* ---- MG ------------------------------------------------------------- */
    li      s10, 0
    li      s9, 0
    li      s8, 0
    li      s7, 8
    csrsi   mstatus, 8
1:  jal     rdmtime
    addi    a0, a0, 500
    li      a1, 0
    jal     set_mtimecmp
    li      t0, MIP_MTIP
    csrw    mie, t0
    mv      s6, s10
2:  beq     s6, s10, 2b             /* wait for the trap */
    addi    s7, s7, -1
    bnez    s7, 1b
    WAIT    2000                    /* MTIP stays 1, MTIE = 0: no more traps */
    csrci   mstatus, 8
    PRINT   "MG 8 timer rounds: traps="
    mv      a0, s10
    jal     puthex
    PRINT   " iterations="
    mv      a0, s8
    jal     puthex
    addi    t0, s10, -8
    addi    t1, s8, -8
    or      t0, t0, t1
    RESULT  " ->", t0

    bnez    s11, 9f
    PRINT   "MTOPI PASS\r\n"
9:  mv      a0, s11
    jal     finish

/* M-mode trap: OpenSBI sbi_trap_aia_irq() style loop. Exceptions fail. */
    .align 4
mtrap:
    csrr    t4, mcause
    bltz    t4, 1f
    PRINT   "unexpected exception mcause="
    csrr    a0, mcause
    jal     puthex
    li      a0, 99
    jal     finish
1:  addi    s10, s10, 1
2:  csrr    t4, CSR_MTOPI
    beqz    t4, 5f
    srli    t4, t4, 16
    addi    s8, s8, 1
    slli    s9, s9, 4
    or      s9, s9, t4
    li      t5, 7
    bne     t4, t5, 3f
    li      t5, MIP_MTIP            /* timer: mask MTIE (sbi_timer_process) */
    csrc    mie, t5
    j       2b
3:  li      t5, 3
    bne     t4, t5, 4f
    li      t5, MSIP0               /* software: clear MSIP (sbi_ipi_process) */
    sw      zero, 0(t5)
    li      t5, 10                  /* let the CLINT clear reach mip */
6:  addi    t5, t5, -1
    bnez    t5, 6b
    j       2b
4:  PRINT   "unexpected mtopi IID="  /* would be "unhandled local interrupt" */
    mv      a0, t4
    jal     puthex
    li      a0, 98
    jal     finish
5:  mret

    DEF_HELPERS
