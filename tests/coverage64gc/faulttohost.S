///////////////////////////////////////////
// faulttohost.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: Testbench: a store to tohost that faults must not report a result.  The store here would report a failure,
//          but PMP denies it, so the test must go on to its handler and report through tohost.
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
    la s0, tohost
    li t0, -1
    csrw pmpaddr1, t0                   // entry 1: RWX everywhere
    srli t0, s0, 2
    andi t0, t0, ~15
    ori t0, t0, 7
    csrw pmpaddr0, t0                   // entry 0: read-only 64 bytes around tohost
    li t0, 0x1F19
    csrw pmpcfg0, t0
    la t0, storetrap
    csrw mtvec, t0
    li s1, 0                            // mcause of the trap
    li t0, 0x1800
    csrc mstatus, t0
    li t0, 0x20800                      // MPRV = 1, MPP = S: the store obeys PMP
    li t1, 3                            // failure code
    csrs mstatus, t0
    sd t1, 0(s0)                        // store access fault
afterstore:
    li t0, 0x20000
    csrc mstatus, t0
    la t0, trap_handler
    csrw mtvec, t0
    li t2, 7
    SC_CHECK_EQ s1, t2, 1
    SC_PASS
    j done

.balign 64
storetrap:
    csrr s1, mcause
    la t0, afterstore
    csrw mepc, t0
    li t0, 0x1800
    csrs mstatus, t0                    // return to M
    mret
