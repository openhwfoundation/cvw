///////////////////////////////////////////
// intwalkstall.S
//
// Written: David_Harris@hmc.edu 26 December 2026
//
// Purpose: An interrupt that becomes pending while an ExternalStall holds a store in Memory must be taken before the
//          store starts its page table walk, so the walk must not set D (RV32 version of the store that misses the TLB
//          in tests/coverage64gc/intextstall.S).  csrsi mip raises a supervisor software interrupt, and the testbench
//          stall injector (slti x0, x0, imm with imm = {length, delay}) sweeps a stall of 1 to 4 cycles across the
//          store.  Covers the IntSquashM_1 row of DTLBMissOrUpdateDAM in lsu.sv.
//          Self-checking: failure index = 1 mepc, 2 PTE at the interrupt; length in s5, delay in s4.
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

#define VA          0x40000000
#define PTE_CLEAN   0x5F                        // A U X W R V, D = 0

main:
    la t0, int_trap
    csrw mtvec, t0
    la t1, pagetable_root                       // VA -> data
    la t0, pagetable_l0
    srli t0, t0, 2
    ori t0, t0, 0x1
    li t2, 0x100*4
    add t1, t1, t2
    sw t0, 0(t1)
    la t0, pagetable_root                       // satp = Sv32
    srli t0, t0, 12
    li t1, 1 << 31
    or t0, t0, t1
    csrw satp, t0
    li t0, 1 << 29                              // menvcfgh.ADUE = 1
    csrs menvcfgh, t0

    li s1, VA
    la s2, data                                 // clean PTE
    srli s2, s2, 2
    ori s2, s2, PTE_CLEAN
    la s8, pagetable_l0
    csrw mideleg, zero
    csrci mip, 2
    li t0, 2
    csrw mie, t0                                // only supervisor software interrupts
    csrsi mstatus, 8

    li s5, 1                                    // stall length
length:
    li s4, 0                                    // stall delay
delay:
    sw s2, 0(s8)                                // clean page, not in the TLB
    sfence.vma
    la t0, injector                             // write slti x0, x0, {length, delay}
    slli t1, s5, 6
    or t1, t1, s4
    slli t1, t1, 20
    li t2, 0x2013
    or t1, t1, t2
    sw t1, 0(t0)
    fence.i
    li t0, 3 << 11                              // translate data accesses as S mode: MPRV = 1, MPP = S, SUM = 1
    csrc mstatus, t0
    li t0, (1 << 17) | (1 << 18) | (1 << 11)
    csrs mstatus, t0
    li s10, 0
    la s3, store
    j injector
.option push
.balign 64
.option norvc
injector:
    nop                                         // replaced by the stall injector
    nop
    nop
    csrsi mip, 2
store:
    sw s1, 0(s1)
    nop
    nop
.option pop
    li t0, 1 << 17
    csrc mstatus, t0
    SC_CHECK_EQ s10, s3, 1
    SC_CHECK_EQ s11, s2, 2
    addi s4, s4, 1
    li t0, 16
    bne s4, t0, delay
    addi s5, s5, 1
    li t0, 5
    bne s5, t0, length

    csrw mie, zero
    csrw satp, zero
    la t0, trap_handler
    csrw mtvec, t0
    SC_PASS
    j done

// Record mepc and the PTE.  MPP = M here, so MPRV has no effect; mret leaves MPP = U, and the page is a user page.
.balign 64
int_trap:
    csrr s10, mepc
    lw s11, 0(s8)
    csrci mip, 2
    mret

.data
.balign 4096
pagetable_root: .fill 1024, 4, 0
pagetable_l0:   .fill 1024, 4, 0
data:           .fill 1024, 4, 0
