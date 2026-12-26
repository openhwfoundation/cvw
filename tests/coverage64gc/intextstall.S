///////////////////////////////////////////
// intextstall.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: An interrupt that a CSR write makes pending must be taken before the next instruction executes, also when an
//          ExternalStall holds that instruction in Memory (issue #2218).  csrsi mip raises a supervisor software
//          interrupt, and the testbench stall injector (slti x0, x0, imm with imm = {length, delay}) sweeps a stall of
//          1 to 4 cycles across the memory access that follows.  If the access started during the stall, it would
//          have to finish first.  The accesses are an uncached load, a load miss, a cbo.inval, and stores to a page
//          with D = 0 with and without a TLB hit, which must not set D before the interrupt is taken.
//          Self-checking: failure index = 1 mepc, 2 PTE at the interrupt; access in s7, length in s5, delay in s4.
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
#define MTIMECMP    0x02004000
#define PTE_CLEAN   0x5F                        // A U X W R V, D = 0

// Run insn at every stall length and delay.  prime = 1 loads the page into the TLB and D$ first.
.macro SWEEP num, prime, insn:vararg
    li s7, \num
    li s5, 1                                    // stall length
1:  li s4, 0                                    // stall delay
2:  la t0, data                                 // the page is clean, and its line is not in the D$
    cbo.flush 0(t0)
    sd s2, 0(s8)
    sfence.vma
    la t0, 3f                                   // write slti x0, x0, {length, delay}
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
  .if \prime
    ld t0, 0(s1)
  .endif
    li s10, 0
    la s3, 4f
    j 3f
.option push
.balign 64
.option norvc
3:  nop                                         // replaced by the stall injector
    nop
    nop
    csrsi mip, 2
4:  \insn
    nop
    nop
.option pop
    li t0, 1 << 17
    csrc mstatus, t0
    SC_CHECK_EQ s10, s3, 1
    SC_CHECK_EQ s11, s2, 2
    addi s4, s4, 1
    li t0, 16
    bne s4, t0, 2b
    addi s5, s5, 1
    li t0, 5
    bne s5, t0, 1b
.endm

main:
    la t0, int_trap
    csrw mtvec, t0
    la t1, pt_l2                                // identity gigapage at 0 for the CLINT; VA -> data
    li t0, 0xDF
    sd t0, 0(t1)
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
    li t1, 8 << 60
    or t0, t0, t1
    csrw satp, t0
    li t0, 1 << 61                              // menvcfg.ADUE = 1
    csrs menvcfg, t0

    li s0, MTIMECMP
    li s1, VA
    la s2, data                                 // clean PTE
    srli s2, s2, 2
    ori s2, s2, PTE_CLEAN
    la s8, pt_l0
    csrw mideleg, zero
    csrci mip, 2
    li t0, 2
    csrw mie, t0                                // only supervisor software interrupts
    csrsi mstatus, 8

    SWEEP 1, 0, lw t0, 0(s0)
    SWEEP 2, 0, ld t0, 0(s1)
    SWEEP 3, 0, cbo.inval 0(s1)
    SWEEP 4, 1, sd s1, 0(s1)
    SWEEP 5, 0, sd s1, 0(s1)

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
    ld s11, 0(s8)
    csrci mip, 2
    mret

.data
.balign 4096
pt_l2:  .fill 512, 8, 0
pt_l1:  .fill 512, 8, 0
pt_l0:  .fill 512, 8, 0
data:   .fill 512, 8, 0
