///////////////////////////////////////////
// walkinstrfault.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: An access fault of the load or store in M must not be reported as an instruction access fault of the
//          fetch behind it when the page table walker starts in the same cycle (hptw.sv: HPTWInstrAccessFault,
//          PR 2224).  A misaligned sd ends in a page whose DTLB entry has D = 0 and names a page that the PMP
//          refuses, while the PTE in memory already names an open one.  It is placed so that the next I$ line is
//          being filled when its second half is translated, which defers the trap.  The walk for D reads the
//          new PTE, so the store must complete and nothing may trap.
//          Adapted from the program by Juhyeong Kim in PR 2224.
//          Self-checking: failure index = 1 store data, 2 instructions behind the store, 3 old page, 0xF0 a trap.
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
    PTE old_page, 0x1FF, t0             // PMP 0: old_page (NAPOT, 4 KiB) is read-only for S; PMP 1: all else is open
    csrw pmpaddr0, t0
    li t0, -1
    srli t0, t0, 10
    csrw pmpaddr1, t0
    li t0, 0x1F19
    csrw pmpcfg0, t0
    li t0, 1 << 61                      // menvcfg.ADUE
    csrs menvcfg, t0
    la t1, root
    PTE level1, 0x01, t0
    sd t0, 40(t1)
    la t1, level1
    PTE level0, 0x01, t0
    sd t0, 0(t1)
    la s1, level0
    PTE first_page, 0xC7, t0            // V R W A D
    sd t0, 0(s1)
    PTE old_page, 0x47, t0              // V R W A, D = 0
    sd t0, 8(s1)
    PTE new_page, 0xC7, s2
    la t0, root
    srli t0, t0, 12
    li t1, 8 << 60                      // Sv39
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li a0, 1
    ecall                               // supervisor mode

    li s3, VA + 0x1000
    li s4, 0x1111111122222222
    li s5, 0
    lw t0, -4(s3)                       // first page in the DTLB and D$
    ld t0, 0(s3)                        // old_page in the DTLB with D = 0
    sd s2, 8(s1)                        // the PTE now names new_page; no sfence.vma
    j 1f
    .align 6
1:  .rept 13
    nop
    .endr
    sd s4, -4(s3)                       // at byte 0x34 of its I$ line
    nop
    nop
    .rept 8
    addi s5, s5, 1                      // the next I$ line
    .endr
    li a0, 3
    ecall                               // machine mode

    la t2, new_page
    lwu t2, 0(t2)
    li t3, 0x11111111
    SC_CHECK_EQ t2, t3, 1
    li t3, 8
    SC_CHECK_EQ s5, t3, 2
    la t2, old_page
    ld t2, 0(t2)
    SC_CHECK_EQ t2, zero, 3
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
first_page: .fill 512, 8, 0
old_page:   .fill 512, 8, 0
new_page:   .fill 512, 8, 0
