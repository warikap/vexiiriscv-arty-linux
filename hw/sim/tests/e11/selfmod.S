// E1.1 (a, c, d): code written by the CPU into DDR (cached, write-back D$)
// and then executed.
//
// The ROM copies payload A to DDR_BASE, runs SYNC, jumps to it (payload
// logs 0xA and returns), then copies payload B to the same address, runs
// SYNC again and jumps (payload logs 0xB). Expected log: 0xA, 0xB.
//
// SYNC is selected at build time:
//   -DSYNC_FENCEI   fence; fence.i   (required sequence, must PASS)
//   -DSYNC_FENCE    fence only       (negative, informative)
//   -DSYNC_NONE     nothing          (negative, informative)
//   -DSYNC_EVICT    dirty D$ lines written back by evicting them (loads from
//                   DDR_BASE + 4 KiB, same sets of the 4 KiB direct-mapped D$),
//                   no fence.i: isolates the I$ invalidation (informative)
// Any trap logs mcause, mepc, mtval and exits with 0x100 | mcause.
#include "../common.inc"

.macro SYNC
#if defined(SYNC_FENCEI)
    fence
    fence.i
#elif defined(SYNC_FENCE)
    fence
#elif defined(SYNC_NONE)
#elif defined(SYNC_EVICT)
    li   t0, DDR_BASE + 4096
    lw   zero, 0(t0)
    lw   zero, 64(t0)
#else
#error "select SYNC_FENCEI, SYNC_FENCE, SYNC_NONE or SYNC_EVICT"
#endif
.endm

    .section .text.start
    .globl _start
_start:
    j    main

// Uncached fetches from the ROM also allocate lines in the I$ (direct-mapped,
// 64 sets x 64 B, set = addr[11:6]). The ROM code after this jump is kept
// out of sets 0-1, which hold the payload at DDR_BASE, so that a stale I$
// line is not evicted by the ROM code itself between the two phases.
    .balign 512
main:
    la   t0, trap_handler
    csrw mtvec, t0
    li   s0, DDR_BASE

    la   a0, payload_a
    la   a1, payload_a_end
    call copy
    SYNC
    jalr ra, 0(s0)

    la   a0, payload_b
    la   a1, payload_b_end
    call copy
    SYNC
    jalr ra, 0(s0)

    li   a0, 0
    EXIT a0

// copy words [a0, a1) from ROM to DDR_BASE (stores go through the D$)
copy:
    mv   t1, s0
1:  lw   t2, 0(a0)
    sw   t2, 0(t1)
    addi a0, a0, 4
    addi t1, t1, 4
    bltu a0, a1, 1b
    ret

    TRAP_HANDLER

// Position-independent payloads (copied to DDR_BASE, never run from ROM).
// Both have the same length and layout, only the logged marker differs;
// they span two 64-byte cache lines.
.macro PAYLOAD marker
    li   t5, \marker
    LOG  t5
    .rept 16
    nop
    .endr
    ret
.endm

    .balign 4
payload_a:
    PAYLOAD 0xA
payload_a_end:
payload_b:
    PAYLOAD 0xB
payload_b_end:
