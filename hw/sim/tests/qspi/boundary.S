/*
 * Position independent payload for the image range boundary test (E6.2-VS):
 * placed so that the frame ends exactly at IMAGE_DDR_END (0x8FFFF000).
 * Prints a line through the testbench console (simctl putc, 0x9F000004)
 * with its own PC in hex, then spins. Only PC-relative addressing.
 */
    .section .text
    .globl _start
_start:
    auipc   s0, 0                   /* s0 = own address (entry) */
    li      t0, 0x9F000000          /* testbench control */
    lla     a0, msg
1:  lbu     t1, 0(a0)
    beqz    t1, 2f
    sw      t1, 4(t0)
    addi    a0, a0, 1
    j       1b
2:  li      t2, 28                  /* print s0 as 8 hex digits */
3:  srl     t1, s0, t2
    andi    t1, t1, 15
    addi    t1, t1, '0'
    li      t3, '9'
    ble     t1, t3, 4f
    addi    t1, t1, 'a' - '0' - 10
4:  sw      t1, 4(t0)
    addi    t2, t2, -4
    bgez    t2, 3b
    li      t1, '\n'
    sw      t1, 4(t0)
5:  j       5b

msg:
    .asciz  "Boundary payload running at pc=0x"
    .balign 4
