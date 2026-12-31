///////////////////////////////////////////
// pbmtmisalignedspill.S
//
// Purpose: Misaligned loads and stores that start in a cacheable page and end in an Svpbmt
//          non-cacheable (NC) page.  The first half is accepted and the second half raises load or
//          store address misaligned.  mtval must hold the misaligned address of the access, not the
//          start of the second half: that rule covers page and access faults only (last access, whose
//          second page is not mapped).
//          Self-checking (WALLY-selfcheck.h): each TRY checks mcause (index), mtval (index + 1) and
//          that a load did not write its destination (index + 2); 0xF0 any other trap.
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
///////////////////////////////////////////

#include "WALLY-init-lib.h"
#include "WALLY-selfcheck.h"

#define VA   0xC0000000             // page 0 cacheable, page 1 NC, page 2 cacheable, page 3 not mapped
#define SENT 0x0123456789ABCDEF     // in the register of each access

// Run insn on adr in supervisor mode with a cold DTLB and check the trap that spilltrap records
.macro TRY insn, adr, cause, tval, idx
    li s0, \adr
    li s3, SENT
    li s10, 0
    sfence.vma
    \insn s3, 0(s0)
    li t2, \cause
    SC_CHECK_EQ s10, t2, \idx
    li t2, \tval
    SC_CHECK_EQ s11, t2, \idx+1
    li t2, SENT
    SC_CHECK_EQ s3, t2, \idx+2
.endm

// PTE for the page at a label, with the given low bits, into reg
.macro PTE label, bits, reg
    la \reg, \label
    srli \reg, \reg, 12
    slli \reg, \reg, 10
    ori \reg, \reg, \bits
.endm

main:
    la t0, spilltrap
    csrw mtvec, t0
    # VA -> roottable[3] -> level1[0] -> level0[0..2]
    PTE level1, 0x01, t1        # non-leaf
    la t0, roottable
    sd t1, 24(t0)
    PTE level0, 0x01, t1
    la t0, level1
    sd t1, 0(t0)
    PTE pages, 0xCF, t1         # V R W X A D
    la t0, level0
    sd t1, 0(t0)                # page 0: cacheable
    addi t1, t1, 0x400
    li t2, 0x2000000000000000   # PBMT = NC
    or t2, t1, t2
    sd t2, 8(t0)                # page 1: NC
    addi t1, t1, 0x400
    sd t1, 16(t0)               # page 2: cacheable
    li t0, 0x4000000000000000   # menvcfg.PBMTE
    csrs menvcfg, t0
    la t0, roottable
    srli t0, t0, 12
    li t1, 0x8000000000000000   # MODE = 8, Sv39
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li a0, 1
    ecall                       # supervisor mode

    TRY lh, VA + 0xFFF, 4, VA + 0xFFF, 1
    TRY lw, VA + 0xFFD, 4, VA + 0xFFD, 4
    TRY ld, VA + 0xFFD, 4, VA + 0xFFD, 7
    TRY sh, VA + 0xFFF, 6, VA + 0xFFF, 10
    TRY sw, VA + 0xFFD, 6, VA + 0xFFD, 13
    TRY sd, VA + 0xFFD, 6, VA + 0xFFD, 16
    TRY ld, VA + 0x1FFD, 4, VA + 0x1FFD, 19     # first half in the NC page
    TRY ld, VA + 0x2FFD, 13, VA + 0x3000, 22    # page fault of the second half

    SC_PASS
    j done

// Misaligned load (4), misaligned store (6) and load page fault (13): record mcause in s10 and mtval in s11,
// then let the library handler skip the instruction.  Everything else goes to sc_trap_handler.
.align 4
spilltrap:
    csrrw t0, mscratch, t0      # t0 = trap stack pointer, mscratch = saved t0
    sd t1, -16(t0)
    sd t2, -24(t0)
    csrr t1, mcause
    li t2, 4
    beq t1, t2, 1f
    li t2, 6
    beq t1, t2, 1f
    li t2, 13
    beq t1, t2, 1f
    ld t2, -24(t0)
    ld t1, -16(t0)
    csrrw t0, mscratch, t0      # restore t0 and the trap stack pointer
    j sc_trap_handler
1:  csrr s10, mcause
    csrr s11, mtval
    ld t2, -24(t0)
    ld t1, -16(t0)
    csrrw t0, mscratch, t0
    j trap_handler

.data
.p2align 12
roottable:
    .fill 2, 8, 0
    .8byte 0x200000CF           # 0x80000000: identity gigapage, V R W X A D
    .fill 509, 8, 0
level1:
    .fill 512, 8, 0
level0:
    .fill 512, 8, 0
pages:
    .fill 3 * 4096, 1, 0x5A
