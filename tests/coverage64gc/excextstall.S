///////////////////////////////////////////
// excextstall.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: An exception that arrives during an ExternalStall must not corrupt the data cache.  A misaligned sd starts in a
//          writable page and ends in an invalid one, so its second half takes a store page fault.  The testbench stall
//          injector (slti x0, x0, imm with imm = {length, delay}) holds ExternalStall for one cycle at each of 64
//          delays, so some pass lines it up with the fault.  Taking the trap during the stall would flush the LSU's
//          spill and page table walker FSMs while M still holds the store, whose first half then writes with the
//          tags of the second half's set.  The test checks mcause, mtval, and that every byte that the sd does not
//          address keeps its value, in the target page and in three other lines of the last cache set.
//          Self-checking: failure index = 1 mcause, 2 mtval, 3 first line, 4 last line, 5 other lines; delay in s4.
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

#define PATTERN    0x0101010101010101
#define PATTERN2   0x3333333333333333
#define LASTLINE   0xFC0                        // offset of the last line of a page

main:
    csrw mie, zero
    la t0, exc_trap
    csrw mtvec, t0
    la t1, pt_l2                                // VA 0x40000000 -> data (R W X), 0x40001000 invalid
    la t0, pt_l1
    srli t0, t0, 2
    ori t0, t0, 0x1
    sd t0, 8(t1)
    la t1, pt_l1
    la t0, pt_l0
    srli t0, t0, 2
    ori t0, t0, 0x1
    sd t0, 0(t1)
    la t1, pt_l0
    la t0, data
    srli t0, t0, 2
    ori t0, t0, 0xCF
    sd t0, 0(t1)
    la t0, pt_l2
    srli t0, t0, 12
    li t1, 8 << 60
    or t0, t0, t1
    csrw satp, t0
    sfence.vma

    li s1, 0x40000FFB                           // sd to the last 5 bytes of the page and 3 bytes of the next
    li s4, 0                                    // delay
delayloop:
    // Fill the first and last lines of the page, and the last lines of three more pages, which share a cache set
    la s2, data
    li t1, PATTERN
    li t2, 0
1:  add t3, s2, t2
    sd t1, 0(t3)
    li t4, LASTLINE
    add t3, t3, t4
    addi t5, t1, 7
    sd t5, 0(t3)
    addi t1, t1, 16
    addi t2, t2, 8
    li t3, 64
    bne t2, t3, 1b
    la t3, others + LASTLINE
    li t4, 4096
    li t5, 3
    li t1, PATTERN2
1:  .irp i, 0, 8, 16, 24, 32, 40, 48, 56
    sd t1, \i(t3)
    .endr
    add t3, t3, t4
    addi t5, t5, -1
    bnez t5, 1b

    // Write slti x0, x0, (1 << 6) | delay
    la t0, injector
    ori t1, s4, 1 << 6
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
    li a0, -1
    li s5, 0
    sfence.vma                                  // both halves walk
.option push
.balign 64
.option norvc
injector:
    nop                                         // replaced by the stall injector
    nop
    sd a0, 0(s1)                                // store page fault on the second half
    nop
    nop
.option pop
resume:
    li t0, 1 << 17
    csrc mstatus, t0
    li t2, 15
    SC_CHECK_EQ s5, t2, 1
    li t2, 0x40001000
    SC_CHECK_EQ s6, t2, 2

    li a1, PATTERN
    li a2, 0
2:  add a3, s2, a2
    ld a4, 0(a3)
    SC_CHECK_EQ a4, a1, 3
    li a4, LASTLINE
    add a3, a3, a4
    ld a4, 0(a3)
    addi a5, a1, 7
    li a6, 56
    bne a2, a6, 3f
    slli a4, a4, 40                             // the sd may have written the last 5 bytes
    slli a5, a5, 40
3:  SC_CHECK_EQ a4, a5, 4
    addi a1, a1, 16
    addi a2, a2, 8
    li a3, 64
    bne a2, a3, 2b

    la a3, others + LASTLINE
    li a2, 4096
    li a5, 3
    li a1, PATTERN2
2:  .irp i, 0, 8, 16, 24, 32, 40, 48, 56
    ld a4, \i(a3)
    SC_CHECK_EQ a4, a1, 5
    .endr
    add a3, a3, a2
    addi a5, a5, -1
    bnez a5, 2b

    addi s4, s4, 1
    li t0, 64
    blt s4, t0, delayloop

    csrw satp, zero
    la t0, trap_handler
    csrw mtvec, t0
    SC_PASS
    j done

// Record the trap and return to s3 in M mode
.balign 64
exc_trap:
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
data:   .fill 512, 8, 0
others: .fill 1536, 8, 0
