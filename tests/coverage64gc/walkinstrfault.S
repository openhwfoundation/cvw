///////////////////////////////////////////
// walkinstrfault.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: An access fault of the load or store in M must not be reported as an instruction access fault of the
//          fetch behind it when the page table walker starts in the same cycle (hptw.sv: HPTWInstrAccessFault,
//          PR 2224).  A misaligned ld ends in a page whose DTLB entry has A = 0 and names a page that the PMP
//          refuses, while the PTE in memory already names an open one.  It is placed so that the next I$ line is
//          being filled when its second half is translated, which defers the trap.  The walk for A reads the
//          new PTE, so the load must complete and nothing may trap.  A load, because the fix of PR 2226 for a
//          store with D = 0 also hides the bug.  Adapted from the program by Juhyeong Kim in PR 2224.
//          Self-checking: failure index = 1 load data, 2 instructions behind the load, 3 no page fault while the
//          entry is loaded, 0xF0 a trap.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

.option norelax
#include "WALLY-init-lib.h"
#include "WALLY-selfcheck.h"
.align 2
.option norvc

#define VA 0x140000000                  // first_page, then old_page or new_page

.macro PTE label, bits, reg
    la \reg, \label
    srli \reg, \reg, 2
    ori \reg, \reg, \bits
.endm

main:
    SC_STRICT_TRAPS
    PTE old_page, 0x1FF, t0             // PMP 0: old_page (NAPOT, 4 KiB) is closed to S; PMP 1: all else is open
    csrw pmpaddr0, t0
    li t0, -1
    srli t0, t0, 10
    csrw pmpaddr1, t0
    li t0, 0x1F18
    csrw pmpcfg0, t0
    la t1, root
    PTE level1, 0x01, t0
    sd t0, 40(t1)
    la t1, level1
    PTE level0, 0x01, t0
    sd t0, 0(t1)
    la s1, level0
    PTE first_page, 0xC7, t0            // V R W A D
    sd t0, 0(s1)
    PTE old_page, 0x87, t0              // V R W D, A = 0
    sd t0, 8(s1)
    PTE new_page, 0xC7, s2
    la t0, root
    srli t0, t0, 12
    li t1, 8 << 60                      // Sv39
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li s3, VA + 0x1000
    li s4, 0
    li s5, 0

    // With ADUE = 0, a load from old_page as S mode puts its PTE in the DTLB with A = 0 and page faults
    li t0, 1 << 61                      // menvcfg.ADUE
    csrc menvcfg, t0
    la t0, loaded
    csrw mtvec, t0
    li t0, 3 << 11
    csrc mstatus, t0
    li t1, (1 << 17) | (1 << 11)        // MPRV = 1, MPP = S
    csrs mstatus, t1
    lw t0, -4(s3)                       // first page in the DTLB and D$
    ld t0, 0(s3)
    .balign 4
loaded:
    li t1, 1 << 17
    csrc mstatus, t1
    csrr t1, mcause
    li t2, 13
    SC_CHECK_EQ t1, t2, 3
    SC_STRICT_TRAPS
    li t0, 1 << 61
    csrs menvcfg, t0
    sd s2, 8(s1)                        // the PTE now names new_page; no sfence.vma
    li a0, 1
    ecall                               // supervisor mode
    j 1f
    .align 6
1:  .rept 13
    nop
    .endr
    ld s4, -4(s3)                       // at byte 0x34 of its I$ line
    nop
    nop
    .rept 8
    addi s5, s5, 1                      // the next I$ line
    .endr
    li a0, 3
    ecall                               // machine mode

    li t3, 0x1111111122222222
    SC_CHECK_EQ s4, t3, 1
    li t3, 8
    SC_CHECK_EQ s5, t3, 2
    SC_PASS
    j done

.data
.align 12
root:
    .fill 2, 8, 0
    .8byte 0x200000CF                   // identity gigapage at 0x80000000
    .fill 509, 8, 0
level1:     .fill 512, 8, 0
level0:     .fill 512, 8, 0
first_page: .fill 511, 8, 0
            .8byte 0x2222222200000000
old_page:   .fill 512, 8, 0
new_page:   .8byte 0x0000000011111111
            .fill 511, 8, 0
