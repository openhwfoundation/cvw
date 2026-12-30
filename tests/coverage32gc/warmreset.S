///////////////////////////////////////////
// warmreset.S
//
// Written: Rose Thompson and GitHub Copilot 30 December 2026
//
// Purpose: Exercise RV32GC cache and bus reset behavior while the SoC is running.
//          The testbench injects four warm resets; the final boot runs to completion.
//
// A component of the Wally configurable RISC-V project.
//
// Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

    .section .text.init
    .globl rvtest_entry_point
rvtest_entry_point:
    csrr t0, mscratch
    bnez t0, fail
    li t0, 1
    csrw mscratch, t0
    j arm

    .balign 64
arm:
    li t0, 8
    // Testbench HINT: request a SoC reset when the next target cache state is reached.
    sltiu x0, x0, 0x52a
1:  addi t0, t0, -1
    bnez t0, 1b
    j cold_code

    .balign 64
    .space 64
cold_code:
    la t0, line
    lw t1, 0(t0)                // D-cache fill.
    sw t1, 0(t0)                // Dirty the line without changing its value.
    cbo.flush (t0)              // D-cache writeback.
    lw t1, 0(t0)
    li t2, 0x1234
    bne t1, t2, fail
    li t0, 1
    j finish
fail:
    li t0, 3
finish:
    la t1, tohost
    sw t0, 0(t1)
2:  j 2b

    .section .tohost,"aw"
    .balign 8
    .globl tohost
tohost:
    .dword 0

    .data
    .balign 64
line:
    .word 0x1234
