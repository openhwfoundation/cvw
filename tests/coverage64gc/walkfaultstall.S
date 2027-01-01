///////////////////////////////////////////
// walkfaultstall.S
//
// Written: David_Harris@hmc.edu 26 December 2026
//
// Purpose: A page fault found by the page table walker during an ExternalStall must be taken when the stall ends.
//          If the walker drops the fault, the load misses in the TLB again and repeats the whole walk, for ever if a
//          stall meets every report.  The testbench stall injector (slti x0, x0, imm with imm = {length, delay})
//          holds ExternalStall for one cycle at each of 64 delays, so some pass lines it up with the fault.  The
//          time from the load to the trap must not grow by another walk.
//          Self-checking: failure index = 1 mcause, 2 mtval, 3 slowest trap (expected = fastest, actual = slowest).
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

#include "WALLY-init-lib.h"
#include "WALLY-selfcheck.h"

#define MARGIN 4                                // cycles that a one-cycle stall may add to the trap

main:
    csrw mie, zero
    la t0, exc_trap
    csrw mtvec, t0
    la t1, pt_l2                                // VA 0x40000000 is invalid in the level 0 table: a three-level walk
    la t0, pt_l1
    srli t0, t0, 2
    ori t0, t0, 0x1
    sd t0, 8(t1)
    la t1, pt_l1
    la t0, pt_l0
    srli t0, t0, 2
    ori t0, t0, 0x1
    sd t0, 0(t1)
    la t0, pt_l2
    srli t0, t0, 12
    li t1, 8 << 60                              // Sv39
    or t0, t0, t1
    csrw satp, t0
    sfence.vma

    li s1, 0x40000000
    li s4, -1                                   // delay; the first pass only warms the caches
    li s8, -1                                   // fastest trap (unsigned)
    li s9, 0                                    // slowest trap
delayloop:
    // Write slti x0, x0, (1 << 6) | delay
    la t0, injector
    andi t1, s4, 63
    ori t1, t1, 1 << 6
    slli t1, t1, 20
    li t2, 0x2013
    or t1, t1, t2
    sw t1, 0(t0)
    fence.i

    li t0, 3 << 11                              // translate data accesses as S mode: MPRV = 1, MPP = S
    csrc mstatus, t0
    li t0, (1 << 17) | (1 << 11)
    csrs mstatus, t0
    la s3, resume
    li s5, 0
.option push
.balign 64
.option norvc
injector:
    nop                                         // replaced by the stall injector
    csrr s10, mcycle
    ld a0, 0(s1)                                // load page fault from the walker
    nop
    nop
.option pop
resume:
    li t0, 1 << 17
    csrc mstatus, t0
    li t2, 13
    SC_CHECK_EQ s5, t2, 1
    SC_CHECK_EQ s6, s1, 2
    bltz s4, next
    sub s11, s11, s10
    bgeu s11, s8, 1f
    mv s8, s11
1:  bgeu s9, s11, next
    mv s9, s11
next:
    addi s4, s4, 1
    li t0, 64
    blt s4, t0, delayloop

    csrw satp, zero
    la t0, trap_handler
    csrw mtvec, t0
    addi t2, s8, MARGIN
    bgeu t2, s9, pass
    SC_CHECK_EQ s9, s8, 3
pass:
    SC_PASS
    j done

// Record the trap and return to s3 in M mode
.balign 64
exc_trap:
    csrr s11, mcycle
    csrr s5, mcause
    csrr s6, mtval
    csrw mepc, s3
    li t0, 3 << 11
    csrs mstatus, t0
    mret

.data
.balign 4096
pt_l2:  .fill 512, 8, 0
pt_l1:  .fill 512, 8, 0
pt_l0:  .fill 512, 8, 0
