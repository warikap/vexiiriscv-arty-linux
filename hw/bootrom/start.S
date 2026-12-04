/*
 * VexiiRiscv Arty boot ROM entry point (reset vector 0x00000000).
 */
    .section .text.start, "ax"
    .globl _start
_start:
    /* Machine-mode trap vector (direct mode) */
    la      t0, trap_entry
    csrw    mtvec, t0
    csrw    mie, zero
    csrw    mstatus, zero

    /* Global pointer and stack (top of BRAM) */
    .option push
    .option norelax
    la      gp, __global_pointer$
    .option pop
    la      sp, _stack_top

    /* Zero .bss (word aligned by the linker script) */
    la      t0, _bss_start
    la      t1, _bss_end
1:  bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b
2:
    call    main
    /* main never returns; if it does, hang */
3:  j       3b

/*
 * int probe_read32(uint32_t addr, uint32_t *val)
 * Guarded load: returns 0 and stores the word, or -1 when the load at
 * probe_read32_insn raised an exception (AXI SLVERR/DECERR -> load access
 * fault); trap_entry then skips the load and sets a0 = -1. In the fault
 * case *val receives a meaningless value.
 */
    .balign 4
    .globl probe_read32
probe_read32:
    mv      t2, a0
    li      a0, 0
probe_read32_insn:
    lw      t2, 0(t2)
    sw      t2, 0(a1)
    ret

/*
 * Trap entry. A trap at probe_read32_insn returns to the next instruction
 * with a0 = -1 (t0/t1 are caller-saved, so clobbering them is invisible to
 * the caller of probe_read32). Any other trap reports mcause/mepc/mtval and
 * hangs; a fresh stack is used because the trap may have been caused by a
 * corrupted sp.
 */
    .balign 4
    .globl trap_entry
trap_entry:
    csrr    t0, mepc
    la      t1, probe_read32_insn
    bne     t0, t1, 5f
    addi    t0, t0, 4
    csrw    mepc, t0
    li      a0, -1
    mret
5:
    la      sp, _stack_top
    csrr    a0, mcause
    csrr    a1, mepc
    csrr    a2, mtval
    call    trap_handler
4:  j       4b
