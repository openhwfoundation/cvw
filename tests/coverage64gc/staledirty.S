///////////////////////////////////////////
// staledirty.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: A store that hits a DTLB entry with D = 0 must use the PTE in memory, because setting D compares the
//          two, even if the page that the entry names would fault (mmu.sv: StoreAmoAccessFaultM and
//          MisalignedFaultAllowedM with UpdateDA, PR 2226).  Each case reads through an old PTE with D = 0, points
//          the PTE at a new page without sfence.vma, and stores.  The PMP refuses stores to the old page of
//          sd, amoadd.d and cbo.zero, and the old page of the misaligned sd is non-cacheable (Svpbmt).
//          Adapted from the program by Juhyeong Kim in PR 2226.
//          Self-checking: failure index = 1 sd, 2 amoadd.d, 3 cbo.zero, 4 misaligned sd, 5 old page, 6 old
//          non-cacheable page, 0xF0 a trap.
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

#define VA 0x140000000                  // one page for each case
#define NC (1 << 61)                    // PBMT = NC

.macro PTE label, bits, reg
    la \reg, \label
    srli \reg, \reg, 2
    ori \reg, \reg, \bits
.endm

// Store with op through a DTLB entry with D = 0 for old (PTE bits hi) while the PTE in memory names new
.macro CASE idx, old, hi, new, op:vararg
    PTE \old, 0x47, t0                  // V R W A, D = 0
    li t1, \hi
    or t0, t0, t1
    sd t0, 8*\idx(s1)
    sfence.vma
    li s3, VA + \idx*4096
    ld t1, 0(s3)                        // the old PTE is in the DTLB
    PTE \new, 0xC7, t0                  // V R W A D
    sd t0, 8*\idx(s1)
    \op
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
    li t0, (3 << 61) | (1 << 7)         // menvcfg.PBMTE, ADUE, CBZE
    csrs menvcfg, t0
    la t1, root
    PTE level1, 0x01, t0
    sd t0, 40(t1)
    la t1, level1
    PTE level0, 0x01, t0
    sd t0, 0(t1)
    la s1, level0
    la t0, root
    srli t0, t0, 12
    li t1, 8 << 60                      // Sv39
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li s4, 0x1111111122222222
    la t0, new2
    sd s4, 0(t0)                        // cbo.zero clears it
    li a0, 1
    ecall                               // supervisor mode

    CASE 0, old_page, 0, new0, sd s4, 0(s3)
    CASE 1, old_page, 0, new1, amoadd.d zero, s4, (s3)
    CASE 2, old_page, 0, new2, cbo.zero 0(s3)
    CASE 3, nc_page, NC, new3, sd s4, 4(s3)
    li a0, 3
    ecall                               // machine mode

    la t2, new0
    ld t2, 0(t2)
    SC_CHECK_EQ t2, s4, 1
    la t2, new1
    ld t2, 0(t2)
    SC_CHECK_EQ t2, s4, 2
    la t2, new2
    ld t2, 0(t2)
    SC_CHECK_EQ t2, zero, 3
    la t2, new3
    ld t2, 4(t2)
    SC_CHECK_EQ t2, s4, 4
    la t2, old_page
    ld t2, 0(t2)
    SC_CHECK_EQ t2, zero, 5
    la t2, nc_page
    ld t2, 4(t2)
    SC_CHECK_EQ t2, zero, 6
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
old_page:   .fill 512, 8, 0
nc_page:    .fill 512, 8, 0
new0:       .fill 512, 8, 0
new1:       .fill 512, 8, 0
new2:       .fill 512, 8, 0
new3:       .fill 512, 8, 0
