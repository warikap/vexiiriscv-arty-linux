/*
 * S-mode test payload for OpenSBI fw_payload (VexiiRiscv Arty).
 *
 * Entered by OpenSBI in S-mode at FW_TEXT_START + FW_PAYLOAD_OFFSET with
 *   a0 = hartid, a1 = FDT address (FW_PAYLOAD_FDT_ADDR), satp = 0.
 */
	.section .text.start, "ax", %progbits
	.globl	_start
_start:
	/* Interrupts off until payload_main() enables what it tests */
	csrw	sie, zero
	csrci	sstatus, 2		/* SIE = 0 */

	lla	sp, _stack_top

	/* Clear .bss (a0/a1 are kept for payload_main) */
	lla	t0, _bss_start
	lla	t1, _bss_end
1:	bgeu	t0, t1, 2f
	sw	zero, 0(t0)
	addi	t0, t0, 4
	j	1b
2:
	lla	t0, trap_entry
	csrw	stvec, t0		/* direct mode */

	call	payload_main

	/* payload_main() must not return; park the hart if it does */
3:	wfi
	j	3b

/*
 * S-mode trap entry: save the caller-saved registers, call
 * trap_handler(scause, sepc, stval) and return with sret. Callee-saved
 * registers are preserved by the C code itself.
 */
	.align	4
	.globl	trap_entry
trap_entry:
	addi	sp, sp, -64
	sw	ra,  0(sp)
	sw	t0,  4(sp)
	sw	t1,  8(sp)
	sw	t2, 12(sp)
	sw	a0, 16(sp)
	sw	a1, 20(sp)
	sw	a2, 24(sp)
	sw	a3, 28(sp)
	sw	a4, 32(sp)
	sw	a5, 36(sp)
	sw	a6, 40(sp)
	sw	a7, 44(sp)
	sw	t3, 48(sp)
	sw	t4, 52(sp)
	sw	t5, 56(sp)
	sw	t6, 60(sp)

	csrr	a0, scause
	csrr	a1, sepc
	csrr	a2, stval
	call	trap_handler

	lw	ra,  0(sp)
	lw	t0,  4(sp)
	lw	t1,  8(sp)
	lw	t2, 12(sp)
	lw	a0, 16(sp)
	lw	a1, 20(sp)
	lw	a2, 24(sp)
	lw	a3, 28(sp)
	lw	a4, 32(sp)
	lw	a5, 36(sp)
	lw	a6, 40(sp)
	lw	a7, 44(sp)
	lw	t3, 48(sp)
	lw	t4, 52(sp)
	lw	t5, 56(sp)
	lw	t6, 60(sp)
	addi	sp, sp, 64
	sret
