/*
 * Hello example entry point at 0x80000000.
 * Boot ROM convention: M-mode, interrupts off, a0 = mhartid, a1 = 0 (no DTB).
 */
    .section .text.start, "ax"
    .globl _start
_start:
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop
    la      sp, _stack_top

    /* keep a0/a1 for main */
    la      t0, _bss_start
    la      t1, _bss_end
1:  bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b
2:
    call    main
3:  j       3b
