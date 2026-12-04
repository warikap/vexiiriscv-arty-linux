// Common definitions for the bare-metal test programs (tb/tb_main.cpp).

.equ SIMCTL,      0x90000000   // testbench control on pBus
.equ SIMCTL_EXIT, 0x0          // write: end of test, value = exit code (0 = PASS)
.equ SIMCTL_PUTC, 0x4          // write: character to stdout
.equ SIMCTL_LOG,  0x8          // write: log a word
.equ CLINT_BASE,  0xF0010000
.equ CLINT_MTIME, 0xF001BFF8
.equ PLIC_BASE,   0xF0C00000
.equ DDR_BASE,    0x80000000

// Exit with the code in register \reg (clobbers t6)
.macro EXIT reg
    li   t6, SIMCTL
    sw   \reg, SIMCTL_EXIT(t6)
1:  j    1b
.endm

// Log the word in register \reg (clobbers t6)
.macro LOG reg
    li   t6, SIMCTL
    sw   \reg, SIMCTL_LOG(t6)
.endm

// Trap handler: log mcause, mepc, mtval, exit with 0x100 | mcause
.macro TRAP_HANDLER
    .balign 4
trap_handler:
    csrr a0, mcause
    LOG  a0
    csrr a1, mepc
    LOG  a1
    csrr a2, mtval
    LOG  a2
    ori  a0, a0, 0x100
    EXIT a0
.endm
