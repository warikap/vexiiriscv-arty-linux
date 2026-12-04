/* Bare-metal test programs for tb/tb_soc.cpp: everything in the 32 KB
 * boot ROM at 0x0 (pBus, writable like the BRAM of the SoC). */
OUTPUT_ARCH("riscv")
ENTRY(_start)
MEMORY { ROM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K }
SECTIONS
{
    .text : { *(.text.start) *(.text*) *(.rodata*) } > ROM
    .data : ALIGN(4) { *(.data*) *(.sdata*) } > ROM
    .bss  : ALIGN(4) { *(.bss*) *(.sbss*) } > ROM
    /DISCARD/ : { *(.riscv.attributes) *(.comment) }
    _stack_top = ORIGIN(ROM) + LENGTH(ROM);
}
