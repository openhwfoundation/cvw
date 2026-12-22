///////////////////////////////////////////
// faultjself.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: Testbench: a fetch that faults must not end the test.  When a jr goes to an address with no memory, the
//          instruction register can still hold the word that followed the jr, here a jump to self (0x0000006f), which
//          the testbench takes as the end of a program once it retires.  The faulting fetch only passes through
//          Memory with its trap, so the test must go on to its handler and report through tohost.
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

main:
    la t0, fetchtrap
    csrw mtvec, t0
    li s2, 0x40000000                   // no memory here: instruction access fault
    li s0, 8                            // passes; the first ones bring the lines into the I$
again:
    j line
.option push
.balign 64
.option norvc
.option norelax
line:
    .rept 15
        nop
    .endr
    jr s2                               // last word of the I$ line
self:
    j self                              // 0x0000006f, first word of the next line
.option pop

.balign 64
fetchtrap:
    csrr s1, mcause
    csrr s3, mepc
    addi s0, s0, -1
    bnez s0, again

    la t0, trap_handler
    csrw mtvec, t0
    li t2, 1
    SC_CHECK_EQ s1, t2, 1
    SC_CHECK_EQ s3, s2, 2
    SC_PASS
    j done
