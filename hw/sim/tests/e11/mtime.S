// E1.1 (b): CLINT mtime at 0xF001BFF8 counts 1 tick per CPU cycle.
// Logs: [0] mtime, [1] mtime after a busy loop (checked by the testbench
// against the cycle stamps of the log writes), [2] mcycle delta and
// [3] time CSR delta over the same window (informative).
#include "../common.inc"

    .section .text.start
    .globl _start
_start:
    la   t0, trap_handler
    csrw mtvec, t0
    li   s1, CLINT_MTIME

    rdcycle s2
    rdtime  s3
    lw   a0, 0(s1)
    LOG  a0

    li   t0, 5000
1:  addi t0, t0, -1
    bnez t0, 1b

    lw   a0, 0(s1)
    LOG  a0
    rdtime  s5
    rdcycle s4
    sub  a0, s4, s2
    LOG  a0
    sub  a0, s5, s3
    LOG  a0

    li   a0, 0
    EXIT a0

    TRAP_HANDLER
