///////////////////////////////////////////
// stallexception.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: An exception that arrives during an ExternalStall waits for the stall to end, and is then taken once
//          (trap.sv: TrapM).  The testbench stall injector (slti x0, x0, imm with imm = {length, delay}) holds
//          ExternalStall for 8 cycles at each of 16 delays, so that some stall covers an ebreak.
//          tests/coverage64gc/excextstall.S checks that such an exception does not corrupt the D$.
//          Self-checking: failure index = 1 number of ebreaks taken, 2 mepc.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

.option norelax                 // linker relaxation would change the alignment
#include "WALLY-init-lib.h"
#include "WALLY-selfcheck.h"
.align 2
.option norvc

.macro STALLEBREAK d
    addi s4, s4, 1
    slti x0, x0, (8 << 6) | \d  // ExternalStall for 8 cycles after \d cycles
    .rept 6
    nop
    .endr
1:  ebreak
    .rept 20
    nop
    .endr
    la t2, 1b
    SC_CHECK_EQ s3, s4, 1
    SC_CHECK_EQ s5, t2, 2
.endm

main:
    csrw mie, zero
    la t0, ebreak_trap
    csrw mtvec, t0
    li s3, 0                    // ebreaks seen by the handler
    li s4, 0                    // ebreaks executed
    .set n, 0
    .rept 16
        STALLEBREAK n
        .set n, n+1
    .endr
    SC_PASS
    j done

// Count ebreaks in s3 and record mepc in s5.  Everything else goes to the WALLY-init-lib.h handler.
.align 4
ebreak_trap:
    csrrw tp, mscratch, tp
    sw t0, -8(tp)
    csrr t0, mcause
    addi t0, t0, -3
    beqz t0, 1f
    lw t0, -8(tp)
    csrrw tp, mscratch, tp
    j trap_handler
1:  addi s3, s3, 1
    csrr s5, mepc
    addi t0, s5, 4
    csrw mepc, t0
    lw t0, -8(tp)
    csrrw tp, mscratch, tp
    mret
