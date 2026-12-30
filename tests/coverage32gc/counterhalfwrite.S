///////////////////////////////////////////
// counterhalfwrite.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: On RV32, a write to either half of a 64-bit counter replaces the increment that the writing instruction
//          would cause, so the other half must not change (csrc.sv: HPMCOUNTERPlusM, issue 2220, PR 2227).
//          The sequences for minstret are from issue 2220.  mhpmcounter19 counts CSR writes.
//          Self-checking: failure index = 1 minstret after a write to minstreth, 2 minstreth after a write to
//          minstret, 3 mhpmcounter19 after a write to mhpmcounter19h.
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
    csrw mcountinhibit, zero

    li t0, 0x100
    csrw minstret, t0
    csrwi minstreth, 2
    csrr t2, minstret
    li t3, 0x100
    SC_CHECK_EQ t2, t3, 1

    li t0, -1
    csrwi minstreth, 5
    csrw minstret, t0
    csrwi minstret, 7                   // must not carry into minstreth
    csrr t2, minstreth
    li t3, 5
    SC_CHECK_EQ t2, t3, 2

    csrwi mhpmevent19, 1                // count CSR writes
    li t0, 0x100
    csrw mhpmcounter19, t0
    csrwi mhpmcounter19h, 3
    csrr t2, mhpmcounter19
    csrwi mhpmevent19, 0
    li t3, 0x100
    SC_CHECK_EQ t2, t3, 3

    SC_PASS
    j done
