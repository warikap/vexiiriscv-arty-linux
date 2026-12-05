/*
 * VexiiRiscv Arty boot ROM linker script.
 * Single 32 KB BRAM region at 0x00000000 (AXI BRAM controller on pBus,
 * writable, uncached): code + read-only data + bss + stack.
 * Only the CRC-32 tables live in DDR (last 4 KB, ROM_DDR_TABLES in
 * platform.h); the rest of the DDR is free for the loaded image (OpenSBI
 * fw_payload at 0x80000000).
 *
 * Initialised writable data (.data/.sdata) is not allowed: the BRAM is
 * loaded only by the bitstream, so after a warm reset (CPU reset without
 * FPGA reconfiguration) modified .data would not be restored.
 */
OUTPUT_ARCH("riscv")
ENTRY(_start)

STACK_SIZE = DEFINED(STACK_SIZE) ? STACK_SIZE : 4K;

MEMORY
{
    BRAM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K
}

SECTIONS
{
    .text : {
        KEEP(*(.text.start))
        *(.text .text.*)
    } > BRAM

    .rodata : ALIGN(4) {
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
    } > BRAM

    .data : ALIGN(4) {
        _data_start = .;
        *(.data .data.*)
        *(.sdata .sdata.*)
        _data_end = .;
    } > BRAM

    .bss (NOLOAD) : ALIGN(4) {
        _bss_start = .;
        *(.sbss .sbss.*)
        *(.bss .bss.*)
        *(COMMON)
        . = ALIGN(4);
        _bss_end = .;
    } > BRAM

    __global_pointer$ = _bss_start + 0x800;

    _end = .;

    /* Stack grows down from the top of the BRAM */
    _stack_top    = ORIGIN(BRAM) + LENGTH(BRAM);
    _stack_bottom = _stack_top - STACK_SIZE;

    /DISCARD/ : {
        *(.comment)
        *(.note .note.*)
        *(.eh_frame .eh_frame_hdr)
    }
}

ASSERT(SIZEOF(.data) == 0, "boot ROM must not use initialised writable data (.data/.sdata)")
ASSERT(_end <= _stack_bottom, "boot ROM image + bss + stack do not fit in 32 KB BRAM")
