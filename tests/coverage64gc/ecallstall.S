///////////////////////////////////////////
// ecallstall.S
//
// Written: David_Harris@hmc.edu 31 December 2026
//
// Purpose: With EXTERNAL_STALL_SUPPORTED = 0 the core must ignore the ExternalStall input.  Catches ExternalStall
//          connected to privileged in place of the gated ExtStall: the trap is then held off while the pipeline moves
//          on, and it is lost.  The testbench stall injector (slti x0, x0, imm with imm = {length, delay}) raises
//          ExternalStall for one cycle at each of 32 delays, so that some pass lines it up with an ecall.
//          Self-checking: failure index = 1 number of ecalls that trapped.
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
    csrr s8, mtvec
    la t0, count_trap
    csrw mtvec, t0
    li s5, 0                                    // number of traps
.option push
.option norvc
.set d, 0
.rept 32
    .balign 64                                  // one line each, so that every pass has the same timing
    slti x0, x0, (1 << 6) | d                   // ExternalStall for 1 cycle after d cycles
    nop
    nop
    nop
    ecall
    nop
    nop
    nop
.set d, d + 1
.endr
.option pop
    .rept 80                                    // let the last stall end
    nop
    .endr
    csrw mtvec, s8
    li t2, 32
    SC_CHECK_EQ s5, t2, 1
    j done

.align 4
count_trap:
    addi s5, s5, 1
    csrr t1, mepc
    addi t1, t1, 4
    csrw mepc, t1
    mret
