// E1.1 (a): the first instruction fetch after reset is a pBus read of the
// reset vector 0x0. The program only exits with 0.
#include "../common.inc"

    .section .text.start
    .globl _start
_start:
    li   a0, 0
    EXIT a0
