///////////////////////////////////////////
// faultfetchstall.S
//
// Written: David_Harris@hmc.edu 29 December 2026
//
// Purpose: An instruction whose fetch faults must not make the memory access that its bits look like while an
//          ExternalStall delays its trap.  A sd is on a page that the PMP makes not executable in S mode, and its line is
//          in the I$.  The testbench stall injector (slti x0, x0, imm with imm = {length, delay}) sweeps a stall of 1, 6
//          and 20 cycles across its trap.  The targets are a CLINT register (uncached) and a line that is not in the D$.
//          Self-checking: failure index = 1 mcause, 2 mepc, 3 target; target in s7, length in s5, delay in s4.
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

#define MTIMECMP 0x02004000

main:
    csrw mie, zero
    la t0, exc_trap
    csrw mtvec, t0
    la t0, noexec                               // PMP 0: noexec page R W, not X; PMP 1: all RWX.  M mode ignores both.
    srli t0, t0, 2
    ori t0, t0, 0x1FF
    csrw pmpaddr0, t0
    li t0, -1
    srli t0, t0, 10
    csrw pmpaddr1, t0
    li t0, 0x1F1B
    csrw pmpcfg0, t0
    la s1, noexec                               // each target has its own sd: the watchdog stops at 100 traps in a row at one PC
    la s2, scratch
    li s6, 0x1111222233334444                   // value that must stay
    li s8, 0xAABBCCDDEEFF0011                   // value of the sd

    li s7, MTIMECMP
targetloop:
    li s5, 1                                    // stall length
lengthloop:
    li s4, 0                                    // stall delay
delayloop:
    sd s6, 0(s7)
    li t0, MTIMECMP
    beq s7, t0, 1f
    cbo.flush 0(s7)                             // the line is not in the D$
1:  la t0, injector                             // write slti x0, x0, {length, delay}
    slli t1, s5, 6
    or t1, t1, s4
    slli t1, t1, 20
    li t2, 0x2013
    or t1, t1, t2
    sw t1, 0(t0)
    fence.i
    mv a5, s2                                   // run the sd in M mode with a harmless target: its line is now in the I$
    jalr ra, 0(s1)
    li t0, 3 << 11
    csrc mstatus, t0
    li t0, 1 << 11                              // MPP = S
    csrs mstatus, t0
    csrw mepc, s1
    mv a5, s7
    la s3, resume
    li s10, 0
    j injector
.option push
.balign 64
.option norvc
injector:
    nop                                         // replaced by the stall injector
    mret                                        // to the sd, whose fetch faults
.option pop
resume:
    li t0, 1
    SC_CHECK_EQ s10, t0, 1
    SC_CHECK_EQ s11, s1, 2
    ld a1, 0(s7)
    SC_CHECK_EQ a1, s6, 3
    addi s4, s4, 1
    li t0, 24
    bne s4, t0, delayloop
    li t0, 20
    beq s5, t0, 2f
    li t1, 6
    beq s5, t1, 1f
    mv s5, t1
    j lengthloop
1:  mv s5, t0
    j lengthloop
2:  la t0, target
    beq s7, t0, 3f
    li t1, -1                                   // no timer interrupt
    sd t1, 0(s7)
    mv s7, t0
    addi s1, s1, 64
    j targetloop
3:  la t0, trap_handler
    csrw mtvec, t0
    SC_PASS
    j done

// Record the trap and return to s3 in M mode
.balign 64
exc_trap:
    csrr s10, mcause
    csrr s11, mepc
    csrw mepc, s3
    li t0, 3 << 11
    csrs mstatus, t0
    mret

.balign 4096
.option push
.option norvc
noexec:
    sd s8, 0(a5)                                // for MTIMECMP
    ret
    .balign 64
    sd s8, 0(a5)                                // for target
    ret
.balign 4096
.option pop

.data
.balign 64
scratch: .fill 8, 8, 0
target:  .fill 8, 8, 0
