///////////////////////////////////////////
// wfiwalk.S
//
// Written: David_Harris@hmc.edu 29 December 2026
//
// Purpose: a page table walk for the fetch behind a waiting wfi
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Sv32, S mode, mstatus.TW = 1.  The wfi is three instructions before the end of its page, so the fetch of the next
// page misses in the ITLB when the wfi gets to the M stage.  Its PTE is flushed, and is in another D$ line than the
// PTE of the page of the wfi, so the walk reads memory.  A machine timer interrupt ends the wait before the time limit.
// Checks: the code behind the wfi ran (index 1), not before the deadline (index 2).

#include "WALLY-init-lib.h"
#include "WALLY-selfcheck.h"

#define PTR      0x01                           // V
#define RX       0x4B                           // V R X A
#define MTIME    0x0200BFF8
#define MTIMECMP 0x02004000

// SETPTE table, index, target, flags: table[index] = PTE for the page of target
.macro SETPTE table, index, target, flags
    la t0, \target
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, \flags
    la t1, \table + 4*\index
    sw t0, 0(t1)
.endm

main:
    li t0, 0xF0
    csrs menvcfg, t0                            // permit cbo.flush in S mode
    SETPTE pt_root, 0x100, pt_l0, PTR
    SETPTE pt_l0, 15, firstpage, RX             // VA 0x4000F000
    SETPTE pt_l0, 16, secondpage, RX            // VA 0x40010000
    la t0, pt_root
    srli t0, t0, 12
    li t1, 1 << 31                              // Sv32, ASID 0
    or t0, t0, t1
    csrw satp, t0
    li t0, 0x200000
    csrs mstatus, t0                            // mstatus.TW = 1
    li a0, 1
    ecall                                       // to S mode

    li s0, 4                                    // repeat with the code in the I$
    li s2, 0x4000FFF0
    la s3, pt_l0 + 4*16
    li s4, MTIME
    li s5, MTIMECMP
    li s8, 0x111
loop:
    lw t0, 0(s4)
    li t1, 3000                                 // enough to reach the wfi
    add s6, t0, t1                              // deadline
    sw s6, 0(s5)                                // mtime stays below 2^32 in this test
    sw zero, 4(s5)
    cbo.flush (s3)
    sfence.vma
    li a0, 0
    jalr ra, 0(s2)
    SC_CHECK_EQ a0, s8, 1
    lw t0, 0(s4)
    sltu t0, t0, s6                             // 1 if mtime < deadline
    mv t2, t0
    SC_CHECK_EQ t2, zero, 2
    addi s0, s0, -1
    bnez s0, loop
    SC_PASS
    j done

.option push
.option norvc
.align 12                                       // before norelax, so that the linker keeps the alignment
.option norelax
firstpage:                                      // mapped at VA 0x4000F000
    .org firstpage + 0xFF0
    nop
    wfi
    nop                                         // the interrupt handler skips this one
    nop
secondpage:                                     // mapped at VA 0x40010000
    li a0, 0x111
    ret
    .org firstpage + 0x2000
.option pop

.data
.align 12
pt_root:
    .fill 8, 4, 0
    .word (0x02000 << 10) | 0xCF                // identity megapage at 0x02000000, for the CLINT: V R W X A D
    .fill 0x200 - 9, 4, 0
    .word (0x80000 << 10) | 0xCF                // identity megapages at 0x80000000 and 0x80400000
    .word (0x80400 << 10) | 0xCF
    .fill 0x400 - 0x202, 4, 0
pt_l0:
    .fill 1024, 4, 0
