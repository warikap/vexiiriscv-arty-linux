/*
 * PLIC rising edge gateway test (step E7.1b-V), runs from the boot ROM.
 *
 * Source 3 = irq_edge[3] (AXI Ethernet Lite ip2intc_irpt in the SoC, a one
 * cycle pulse) has the rising edge gateway of patch 0001-plic-edge-sources
 * (PlicGatewayRisingEdge, 1-bit pending). The testbench drives one-cycle
 * pulses through simctl +0x1C (now) and +0x24 (after a delay, mask +0x28).
 * Source 2 = irq[2] (simctl +0x14 level) keeps a level gateway.
 * PLIC @ 0xF0C0_0000: priority 4*id, pending +0x1000, enable +0x2000 +
 * 0x80*ctx, threshold +0x200000 + 0x1000*ctx, claim/complete +4.
 * Context 0 = M (MEIP), context 1 = S (SEIP).
 *
 * Tests (each prints "E<x> ... PASS|FAIL"):
 *   EA  pulse with the gateway free (polling): MEIP, pending[3], claim = 3,
 *       pending cleared by the claim, complete, then nothing (MEIP = 0,
 *       pending = 0, claim = 0)
 *   EB  same through an M-mode trap: mcause 0x8000000B, claim 3, one trap
 *   EC  context 1 (S): SEIP (MEIP = 0), claim/complete through context 1
 *   ED  pulse between claim and complete of the previous request of source 3:
 *       no MEIP and pending[3] = 0 while in service; after the complete MEIP,
 *       claim = 3 again, then nothing
 *   EE  same in an M-mode handler (pulse after the claim, before the
 *       complete): two traps with claim 3
 *   EF  two pulses in one claim..complete window: one new request only
 *   EG  two pulses before the claim (request not claimed yet): the second
 *       one is kept, one more request after the complete
 *   EH  pulse with enable[3] = 0: pending[3] = 1, no MEIP, claim = 0; after
 *       enable MEIP, claim 3, complete, nothing
 *   EI  pulse with priority[3] = 0: pending[3] = 1, no MEIP, claim = 0;
 *       priority 1 -> MEIP, claim 3, complete, nothing
 *   EJ  level on source 3 (irq_edge level held high): one request only
 *       (rising edge gateway), none after the complete while still high
 *   EK  source 2 (level gateway) unchanged: level held -> request again after
 *       every complete; low -> nothing
 *   EL  sweep: a request of source 3 is pending, a second pulse is scheduled
 *       1..EL_MAX cycles later while the CPU claims and completes it; for
 *       every delay exactly one more claim of 3 must follow (pulse before
 *       the claim, inside claim..complete, in the completion cycle or after)
 * Exit code = number of failed tests.
 *
 * t4-t6 belong to the trap handler; s11 counts failures; s5 = errors of the
 * current test.
 */
#include "../soc.inc"

.equ EL_MAX, 160

/* EXPECT reg, value: s5 |= reg ^ value (clobbers t0) */
.macro EXPECT reg, val
    li      t0, \val
    xor     t0, \reg, t0
    or      s5, s5, t0
.endm
/* EXPECTM reg, mask, value: s5 |= (reg & mask) ^ value (clobbers t0, t1) */
.macro EXPECTM reg, mask, val
    li      t1, \mask
    and     t0, \reg, t1
    li      t1, \val
    xor     t0, t0, t1
    or      s5, s5, t0
.endm
/* SHOW "text", reg: print text and reg in hex */
.macro SHOW str, reg
    mv      s10, \reg
    PRINT   "\str"
    mv      a0, s10
    jal     puthex
.endm
/* PULSE mask: one-cycle pulse on irq_edge now */
.macro PULSE mask
    li      t0, SIMCTL
    li      t1, \mask
    sw      t1, SIM_EDGE(t0)
    lw      t1, SIM_EDGE(t0)        /* read back: the write has reached the testbench */
.endm
.macro CLAIM0 reg
    li      t0, PLIC_CLAIM0
    lw      \reg, 0(t0)
.endm
.macro COMPLETE0 reg
    li      t0, PLIC_CLAIM0
    sw      \reg, 0(t0)
.endm
.macro PENDING reg
    li      t0, PLIC_PENDING
    lw      \reg, 0(t0)
.endm
.macro SETPRIO id, val
    li      t0, PLIC_BASE + 4 * \id
    li      t1, \val
    sw      t1, 0(t0)
.endm
.macro SETEN0 val
    li      t0, PLIC_EN0
    li      t1, \val
    sw      t1, 0(t0)
.endm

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
    PRINT   "\r\nVexiiRiscv PLIC edge gateway test\r\n"

    /* PLIC: priority 1 = 0, 2 = 2, 3 = 1; thresholds 0; context 1 off */
    SETPRIO 1, 0
    SETPRIO 2, 2
    SETPRIO 3, 1
    li      t0, PLIC_THR0
    sw      zero, 0(t0)
    li      t0, PLIC_THR1
    sw      zero, 0(t0)
    li      t0, PLIC_EN1
    sw      zero, 0(t0)
    SETEN0  (1 << 3)
    jal     drain

/* ---- EA: pulse, gateway free (polling) -------------------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0                 /* MEIP visible in mip, MIE = 0 */
    PULSE   (1 << 3)
    WAIT    50
    csrr    s1, mip
    PENDING s2
    CLAIM0  s3
    PENDING s4
    COMPLETE0 s3
    WAIT    200
    csrr    s6, mip
    PENDING s7
    CLAIM0  s8
    jal     complete_s8
    li      s5, 0
    EXPECTM s1, MIP_MEIP, MIP_MEIP
    EXPECTM s2, 8, 8
    EXPECT  s3, 3
    EXPECTM s4, 8, 0
    EXPECTM s6, MIP_MEIP, 0
    EXPECTM s7, 8, 0
    EXPECT  s8, 0
    lw      t2, irq_count
    or      s5, s5, t2
    SHOW    "EA pulse, gateway free: mip=", s1
    SHOW    " pending=", s2
    SHOW    " claim=", s3
    SHOW    " pending after claim=", s4
    SHOW    " | after complete: mip=", s6
    SHOW    " pending=", s7
    SHOW    " claim=", s8
    RESULT  "", s5

/* ---- EB: pulse -> M trap ------------------------------------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    csrsi   mstatus, 8
    PULSE   (1 << 3)
    WAIT    3000
    csrci   mstatus, 8
    lw      s1, irq_count
    lw      s2, irq_cause
    lw      s3, irq_id
    lw      s4, irq_ids
    li      s5, 0
    EXPECT  s1, 1
    EXPECT  s2, 0x8000000B
    EXPECT  s3, 3
    EXPECT  s4, 3
    SHOW    "EB trap: traps=", s1
    SHOW    " mcause=", s2
    SHOW    " claim=", s3
    SHOW    " ids=", s4
    RESULT  "", s5

/* ---- EC: context 1 (S) ---------------------------------------------------- */
    jal     clear_state
    SETEN0  0
    li      t0, PLIC_EN1
    li      t1, (1 << 3)
    sw      t1, 0(t0)
    li      t0, MIP_MEIP | MIP_SEIP
    csrw    mie, t0
    PULSE   (1 << 3)
    WAIT    50
    csrr    s1, mip
    li      t0, PLIC_CLAIM1
    lw      s2, 0(t0)
    lw      s3, 0(t0)               /* nothing else */
    sw      s2, 0(t0)               /* complete */
    WAIT    200
    csrr    s4, mip
    lw      s6, 0(t0)
    li      s5, 0
    EXPECTM s1, MIP_MEIP | MIP_SEIP, MIP_SEIP
    EXPECT  s2, 3
    EXPECT  s3, 0
    EXPECTM s4, MIP_MEIP | MIP_SEIP, 0
    EXPECT  s6, 0
    beqz    s6, 1f
    li      t0, PLIC_CLAIM1
    sw      s6, 0(t0)
1:  li      t0, PLIC_EN1
    sw      zero, 0(t0)
    SETEN0  (1 << 3)
    SHOW    "EC context S: mip=", s1
    SHOW    " claim1=", s2
    SHOW    " claim1 again=", s3
    SHOW    " | after complete: mip=", s4
    SHOW    " claim1=", s6
    RESULT  "", s5

/* ---- ED: pulse between claim and complete (polling) ------------------------ */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    PULSE   (1 << 3)
    WAIT    50
    CLAIM0  s1                      /* 3, gateway now waits for completion */
    PULSE   (1 << 3)                /* in the claim..complete window */
    WAIT    200
    csrr    s2, mip
    PENDING s3
    COMPLETE0 s1
    WAIT    50
    csrr    s4, mip
    PENDING s6
    CLAIM0  s7                      /* 3 again */
    COMPLETE0 s7
    WAIT    200
    csrr    s8, mip
    CLAIM0  s9
    jal     complete_s9
    li      s5, 0
    EXPECT  s1, 3
    EXPECTM s2, MIP_MEIP, 0
    EXPECTM s3, 8, 0
    EXPECTM s4, MIP_MEIP, MIP_MEIP
    EXPECTM s6, 8, 8
    EXPECT  s7, 3
    EXPECTM s8, MIP_MEIP, 0
    EXPECT  s9, 0
    SHOW    "ED pulse in claim..complete: claim=", s1
    SHOW    " in window: mip=", s2
    SHOW    " pending=", s3
    SHOW    " | after complete: mip=", s4
    SHOW    " pending=", s6
    SHOW    " claim=", s7
    SHOW    " | after 2nd complete: mip=", s8
    SHOW    " claim=", s9
    RESULT  "", s5

/* ---- EE: pulse inside the M-mode handler ----------------------------------- */
    jal     clear_state
    li      t0, 1
    la      t1, pulse_in_handler
    sw      t0, 0(t1)
    li      t0, MIP_MEIP
    csrw    mie, t0
    csrsi   mstatus, 8
    PULSE   (1 << 3)
    WAIT    5000
    csrci   mstatus, 8
    lw      s1, irq_count
    lw      s2, irq_ids
    lw      s3, pulse_in_handler
    li      s5, 0
    EXPECT  s1, 2
    EXPECT  s2, 0x33
    EXPECT  s3, 0
    SHOW    "EE pulse in the handler (after claim, before complete): traps=", s1
    SHOW    " ids=", s2
    RESULT  "", s5

/* ---- EF: two pulses in one claim..complete window ----------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    PULSE   (1 << 3)
    WAIT    50
    CLAIM0  s1
    PULSE   (1 << 3)
    WAIT    30
    PULSE   (1 << 3)
    WAIT    30
    COMPLETE0 s1
    WAIT    50
    jal     count_claims            /* a0 = claims of 3, a1 = other claims */
    mv      s2, a0
    mv      s3, a1
    li      s5, 0
    EXPECT  s1, 3
    EXPECT  s2, 1
    EXPECT  s3, 0
    SHOW    "EF two pulses in one window: first claim=", s1
    SHOW    " further claims of 3=", s2
    SHOW    " other=", s3
    RESULT  "", s5

/* ---- EG: two pulses before the claim --------------------------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    PULSE   (1 << 3)
    WAIT    30
    PULSE   (1 << 3)                /* request 3 pending, not claimed */
    WAIT    50
    jal     count_claims
    mv      s2, a0
    mv      s3, a1
    li      s5, 0
    EXPECT  s2, 2
    EXPECT  s3, 0
    SHOW    "EG two pulses before the claim: claims of 3=", s2
    SHOW    " other=", s3
    RESULT  "", s5

/* ---- EH: pulse with enable[3] = 0 ------------------------------------------ */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    SETEN0  0
    PULSE   (1 << 3)
    WAIT    50
    csrr    s1, mip
    PENDING s2
    CLAIM0  s3                      /* 0: not enabled */
    jal     complete_s3
    WAIT    500
    PENDING s4                      /* still pending */
    SETEN0  (1 << 3)
    WAIT    50
    csrr    s6, mip
    jal     count_claims
    mv      s7, a0
    mv      s8, a1
    li      s5, 0
    EXPECTM s1, MIP_MEIP, 0
    EXPECTM s2, 8, 8
    EXPECT  s3, 0
    EXPECTM s4, 8, 8
    EXPECTM s6, MIP_MEIP, MIP_MEIP
    EXPECT  s7, 1
    EXPECT  s8, 0
    SHOW    "EH pulse with enable=0: mip=", s1
    SHOW    " pending=", s2
    SHOW    " claim=", s3
    SHOW    " pending later=", s4
    SHOW    " | enable: mip=", s6
    SHOW    " claims of 3=", s7
    SHOW    " other=", s8
    RESULT  "", s5

/* ---- EI: pulse with priority[3] = 0 ---------------------------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    SETPRIO 3, 0
    PULSE   (1 << 3)
    WAIT    50
    csrr    s1, mip
    PENDING s2
    CLAIM0  s3
    jal     complete_s3
    WAIT    500
    PENDING s4
    SETPRIO 3, 1
    WAIT    50
    csrr    s6, mip
    jal     count_claims
    mv      s7, a0
    mv      s8, a1
    li      s5, 0
    EXPECTM s1, MIP_MEIP, 0
    EXPECTM s2, 8, 8
    EXPECT  s3, 0
    EXPECTM s4, 8, 8
    EXPECTM s6, MIP_MEIP, MIP_MEIP
    EXPECT  s7, 1
    EXPECT  s8, 0
    SHOW    "EI pulse with priority=0: mip=", s1
    SHOW    " pending=", s2
    SHOW    " claim=", s3
    SHOW    " pending later=", s4
    SHOW    " | priority 1: mip=", s6
    SHOW    " claims of 3=", s7
    SHOW    " other=", s8
    RESULT  "", s5

/* ---- EJ: level held on source 3 (edge gateway) ----------------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    li      t0, SIMCTL
    li      t1, (1 << 3)
    sw      t1, SIM_EDGELVL(t0)
    WAIT    50
    jal     count_claims            /* one claim, the level stays high */
    mv      s1, a0
    mv      s2, a1
    WAIT    500
    csrr    s3, mip
    PENDING s4
    li      t0, SIMCTL
    sw      zero, SIM_EDGELVL(t0)
    WAIT    50
    PENDING s6
    li      s5, 0
    EXPECT  s1, 1
    EXPECT  s2, 0
    EXPECTM s3, MIP_MEIP, 0
    EXPECTM s4, 8, 0
    EXPECTM s6, 8, 0
    SHOW    "EJ level held on source 3: claims of 3=", s1
    SHOW    " other=", s2
    SHOW    " | still high after complete: mip=", s3
    SHOW    " pending=", s4
    RESULT  "", s5

/* ---- EK: source 2 (level gateway) unchanged ------------------------------- */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    SETEN0  (1 << 2) | (1 << 3)
    li      t0, SIMCTL
    li      t1, (1 << 2)
    sw      t1, SIM_IRQLVL(t0)
    WAIT    50
    CLAIM0  s1                      /* 2 */
    COMPLETE0 s1
    WAIT    50
    CLAIM0  s2                      /* 2 again: level still high */
    li      t0, SIMCTL
    sw      zero, SIM_IRQLVL(t0)
    WAIT    50
    COMPLETE0 s2
    WAIT    50
    csrr    s3, mip
    CLAIM0  s4
    jal     complete_s4
    SETEN0  (1 << 3)
    li      s5, 0
    EXPECT  s1, 2
    EXPECT  s2, 2
    EXPECTM s3, MIP_MEIP, 0
    EXPECT  s4, 0
    SHOW    "EK level source 2: claim=", s1
    SHOW    " claim after complete (level high)=", s2
    SHOW    " | low: mip=", s3
    SHOW    " claim=", s4
    RESULT  "", s5

/* ---- EL: sweep of the second pulse around claim / complete ------------------ */
    jal     clear_state
    li      t0, MIP_MEIP
    csrw    mie, t0
    li      t0, SIMCTL
    li      t1, (1 << 3)
    sw      t1, SIM_EDGEMASK(t0)
    li      s1, 1                   /* delay */
    li      s2, 0                   /* delays with a wrong result */
    li      s3, 0                   /* total further claims of 3 */
    li      s4, 0                   /* first bad delay */
1:  PULSE   (1 << 3)
    WAIT    40
    li      t0, SIMCTL
    sw      s1, SIM_EDGESCHED(t0)   /* second pulse s1 cycles from now */
    CLAIM0  s6
    COMPLETE0 s6
    WAIT    (EL_MAX + 100)
    jal     count_claims
    add     s3, s3, a0
    addi    t2, a0, -1
    or      t2, t2, a1
    addi    t1, s6, -3
    or      t2, t2, t1
    beqz    t2, 2f
    addi    s2, s2, 1
    bnez    s4, 2f
    mv      s4, s1
2:  addi    s1, s1, 1
    li      t0, EL_MAX
    ble     s1, t0, 1b
    li      s5, 0
    or      s5, s5, s2
    EXPECT  s3, EL_MAX
    li      t2, EL_MAX
    SHOW    "EL sweep delay 1..", t2
    SHOW    ": further claims of 3=", s3
    SHOW    " wrong delays=", s2
    SHOW    " first wrong=", s4
    RESULT  "", s5

/* ---- end ------------------------------------------------------------------ */
    PRINT   "irq_edge pulses: "
    li      t0, SIMCTL
    lw      a0, SIM_EDGE(t0)
    jal     puthex
    PRINT   "\r\nfailed tests: "
    mv      a0, s11
    jal     puthex
    PRINT   "\r\n"
    beqz    s11, 1f
    PRINT   "PLIC EDGE FAIL\r\n"
    j       2f
1:  PRINT   "PLIC EDGE PASS\r\n"
2:  mv      a0, s11
    j       finish

/* count_claims: claim/complete context 0 until claim = 0 (30 cycles after
 * every complete); a0 = claims of 3, a1 = other claims (clobbers t0-t3, a2) */
count_claims:
    mv      t3, ra
    li      a0, 0
    li      a1, 0
1:  li      t0, PLIC_CLAIM0
    lw      a2, 0(t0)
    beqz    a2, 3f
    sw      a2, 0(t0)
    li      t0, 3
    bne     a2, t0, 2f
    addi    a0, a0, 1
    j       4f
2:  addi    a1, a1, 1
4:  li      t0, 32
    bge     a0, t0, 3f              /* runaway guard */
    WAIT    30
    j       1b
3:  mv      ra, t3
    ret

complete_s3:
    beqz    s3, 1f
    li      t0, PLIC_CLAIM0
    sw      s3, 0(t0)
1:  ret
complete_s4:
    beqz    s4, 1f
    li      t0, PLIC_CLAIM0
    sw      s4, 0(t0)
1:  ret
complete_s8:
    beqz    s8, 1f
    li      t0, PLIC_CLAIM0
    sw      s8, 0(t0)
1:  ret
complete_s9:
    beqz    s9, 1f
    li      t0, PLIC_CLAIM0
    sw      s9, 0(t0)
1:  ret

/* drain: claim/complete everything left from reset */
drain:
    mv      s10, ra
    jal     count_claims
    mv      ra, s10
    ret

/* clear_state: counters zero, mie = 0, mstatus.MIE = 0 */
clear_state:
    la      t0, irq_count
    sw      zero, 0(t0)
    sw      zero, 4(t0)
    sw      zero, 8(t0)
    sw      zero, 12(t0)
    csrw    mie, zero
    csrci   mstatus, 8
    ret

    DEF_HELPERS

/* M-mode trap handler (t4-t6 only): claim, record, optional pulse, complete */
    .balign 4
mtrap:
    csrr    t4, mcause
    bgez    t4, m_unexpected
    la      t5, irq_cause
    sw      t4, 0(t5)
    li      t5, 0x8000000B
    bne     t4, t5, 2f
    li      t5, PLIC_CLAIM0
    lw      t4, 0(t5)               /* claim */
    la      t6, irq_id
    sw      t4, 0(t6)
    lw      t6, irq_ids             /* irq_ids = irq_ids << 4 | id */
    slli    t6, t6, 4
    or      t6, t6, t4
    la      t5, irq_ids
    sw      t6, 0(t5)
    lw      t6, pulse_in_handler
    beqz    t6, 1f
    addi    t6, t6, -1
    la      t5, pulse_in_handler
    sw      t6, 0(t5)
    li      t5, SIMCTL
    li      t6, (1 << 3)
    sw      t6, SIM_EDGE(t5)        /* pulse after the claim, before the complete */
    lw      t6, SIM_EDGE(t5)
1:  li      t5, PLIC_CLAIM0
    sw      t4, 0(t5)               /* complete */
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

    .section .bss
    .balign 4
irq_count:  .word 0
irq_cause:  .word 0
irq_id:     .word 0
irq_ids:    .word 0
pulse_in_handler: .word 0
