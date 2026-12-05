/* S-mode test payload, linked at FW_TEXT_START + FW_PAYLOAD_OFFSET */
OUTPUT_ARCH(riscv)
ENTRY(_start)

PAYLOAD_BASE = DEFINED(PAYLOAD_BASE) ? PAYLOAD_BASE : 0x80400000;
STACK_SIZE   = 8K;

SECTIONS
{
	. = PAYLOAD_BASE;

	.text : {
		KEEP(*(.text.start))
		*(.text .text.*)
	}

	.rodata : ALIGN(8) {
		*(.rodata .rodata.* .srodata .srodata.*)
	}

	.data : ALIGN(8) {
		*(.data .data.* .sdata .sdata.*)
	}

	/* Not part of payload.bin: cleared by start.S */
	.bss (NOLOAD) : ALIGN(8) {
		_bss_start = .;
		*(.sbss .sbss.* .bss .bss.* COMMON)
		. = ALIGN(8);
		_bss_end = .;
	}

	.stack (NOLOAD) : ALIGN(16) {
		. += STACK_SIZE;
		_stack_top = .;
	}

	_payload_end = .;

	/DISCARD/ : { *(.comment) *(.note .note.*) *(.eh_frame*) }
}
