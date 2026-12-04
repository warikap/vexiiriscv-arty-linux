/* Bare-metal test programs: everything in the boot ROM at 0x0 (pBus). */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY { ROM (rx) : ORIGIN = 0x00000000, LENGTH = 64K }
SECTIONS
{
    .text : { *(.text.start) *(.text*) *(.rodata*) } > ROM
    /DISCARD/ : { *(.data*) *(.bss*) *(.riscv.attributes) *(.comment) }
}
