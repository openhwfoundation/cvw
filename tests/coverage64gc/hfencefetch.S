///////////////////////////////////////////
// hfencefetch.S
//
// Written: David_Harris@hmc.edu 29 December 2026
//
// Purpose: TLB fences with rs2 != x0 must not disturb the fetch of a page-crossing instruction behind them
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Sv39.  sinval.vma, hfence.vvma, hfence.gvma, hinval.vvma, and hinval.gvma make the ITLB miss for one cycle but keep
// global entries when rs2 is not x0.  The instruction two after the fence starts in the last halfword of the global
// page at VA 0x401FF000 and ends in the page at 0x40200000, which has another level 0 table.  If the fetch is not
// flushed, it goes on while the walker works for its first half, and the walk mixes the two addresses: an instruction
// page fault, a wrong line in the D$, or a translation to decoypage.
// cbo.flush makes the walk slow enough: it reads the level 0 entry from memory.
// All five run in HS mode, then sinval.vma in VS mode with two-stage translation.  Without H, only the first runs.

#include "WALLY-init-lib.h"
#include "WALLY-selfcheck.h"

#define PTR 0x01                                // V
#define RXG 0xEB                                // V R X G A D

// SETPTE table, index, target, flags: table[index] = PTE for the page of target
.macro SETPTE table, index, target, flags
    la t0, \target
    srli t0, t0, 12
    slli t0, t0, 10
    ori t0, t0, \flags
    la t1, \table + 8*\index
    sd t0, 0(t1)
.endm

// FENCESEQ offset, fence: the fence, and a jump to the page-crossing instruction
.macro FENCESEQ offset, fence:vararg
    .org firstpage + \offset
    \fence
    nop
    j cross
.endm

main:
    SC_STRICT_TRAPS                             // an instruction page fault fails the test
    li t0, 0xF0
    csrs menvcfg, t0                            // permit cbo.flush in S mode
    SETPTE pt_root, 1, pt_l1, PTR
    SETPTE pt_l1, 0, pt_l0a, PTR                // 0x40000000 to 0x401FFFFF
    SETPTE pt_l1, 1, pt_l0b, PTR                // 0x40200000 to 0x403FFFFF
    SETPTE pt_l0a, 0, decoypage, RXG            // VA 0x40000000, only reached by a mixed walk
    SETPTE pt_l0a, 511, firstpage, RXG          // VA 0x401FF000
    SETPTE pt_l0b, 0, secondpage, RXG           // VA 0x40200000
    la s3, pt_l0a + 8*511
    la s4, pt_root + 8
    la s5, pt_l0a
    ld s6, 0(s5)                                // the entry must still read this value at the end
    la s7, pt_l1
    li s8, 0x111
    li a3, 1                                    // an ASID or VMID, not x0
    la s9, pt_root
    srli s9, s9, 12
    li t1, 8 << 60                              // Sv39, ASID 0
    or s9, s9, t1
    csrw satp, s9
    sfence.vma

    csrr s11, misa
    andi s11, s11, 0x80                         // H
    li s1, 1                                    // number of sequences to run
    beqz s11, hsmode
    li s1, 5
hsmode:
    li a0, 1
    ecall                                       // to S mode or HS mode
    li s2, 0x401FFA40                           // first sequence
nextseq:
    jal s10, run
    addi s2, s2, 0x40
    addi s1, s1, -1
    bnez s1, nextseq
    bnez s11, vsmode
    SC_PASS
    j done

vsmode:
    li a0, 3
    ecall                                       // to M mode
    li t0, 0xF0
    csrs henvcfg, t0                            // permit cbo.flush in VS mode
    csrw vsatp, s9
    la t0, pt_g
    srli t0, t0, 12
    li t1, 8 << 60                              // Sv39x4, VMID 0
    or t0, t0, t1
    csrw hgatp, t0
    hfence.vvma
    hfence.gvma
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x8000000800                         // MPV = 1, MPP = S
    csrs mstatus, t0
    la t0, 1f
    csrw mepc, t0
    mret                                        // to VS mode
1:  li s2, 0x401FFA40                           // sinval.vma
    jal s10, run
    SC_PASS
    la t0, tohost                               // the trap handler does not take ecall from VS mode
    li t1, 1
    sd t1, 0(t0)
    j self_loop

// run: call the sequence at s2 until the branch predictor knows its jump, and check its result.  Returns to s10
run:
    li s0, 6
loop:
    fence.i
    cbo.flush (s3)
    ld t0, 0(s4)                                // the upper levels of the walk hit in the D$
    ld t0, 0(s7)
    li a0, 0
    jalr ra, 0(s2)
    SC_CHECK_EQ a0, s8, 1
    addi s0, s0, -1
    bnez s0, loop
    ld t2, 0(s5)
    SC_CHECK_EQ t2, s6, 2
    jr s10

.option push
.option norvc
.align 12                                       // before norelax, so that the linker keeps the alignment
.option norelax
firstpage:                                      // mapped at VA 0x401FF000
    FENCESEQ 0xA40, sinval.vma zero, a3
    FENCESEQ 0xA80, hfence.vvma zero, a3
    FENCESEQ 0xAC0, hfence.gvma zero, a3
    FENCESEQ 0xB00, hinval.vvma zero, a3
    FENCESEQ 0xB40, hinval.gvma zero, a3
    .org firstpage + 0xFFE
cross:
    .hword 0x0513                               // addi a0, x0, imm: lower half
secondpage:                                     // mapped at VA 0x40200000
    .hword 0x1110                               // imm = 0x111
    .hword 0x8082                               // ret
    .org firstpage + 0x2000                     // .align after norelax does not align the page
decoypage:
    .hword 0x2220                               // imm = 0x222
    .hword 0x8082                               // ret
    .org firstpage + 0x3000
.option pop

.data
.align 14
pt_g:                                           // G-stage root: 16 KiB
    .dword 0, 0
    .dword 0x200000DF                           // identity gigapage at 0x80000000, V R W X U A D
    .fill 2045, 8, 0
pt_root:
    .dword 0, 0
    .dword 0x200000CF                           // VPN2=2: identity gigapage at 0x80000000, V R W X A D
    .fill 509, 8, 0
pt_l1:
    .fill 512, 8, 0
pt_l0a:
    .fill 512, 8, 0
pt_l0b:
    .fill 512, 8, 0
