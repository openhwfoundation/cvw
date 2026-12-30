///////////////////////////////////////////
// bootromaccess.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: rv32gc: data accesses to the boot ROM (0x1000), which is readable and executable but not writable.  Loads and
//          cbo.clean, cbo.flush, and cbo.inval, which are permitted wherever loads are, complete.  Stores, atomics, and
//          cbo.zero take access faults with mtval = the address.  M mode; PMP allows everything.  The loads go to x0,
//          because the testbench loads nothing into the boot ROM for these tests.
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

#define BOOTROM  0x00001000

.option norvc

// ACCESS cause, index, instruction: the instruction must trap with this mcause and mtval = s0, or not trap if cause = 0.
// The library handler skips an instruction that traps.
.macro ACCESS cause, index, insn
    csrw mcause, zero
    csrw mtval, zero
    \insn
    csrr t3, mcause
    li t4, \cause
    SC_CHECK_EQ t3, t4, \index
    csrr t3, mtval
.if \cause
    SC_CHECK_EQ t3, s0, \index+1
.else
    SC_CHECK_EQ t3, zero, \index+1
.endif
.endm

main:
    li s0, BOOTROM
    ACCESS 0,  1, "lb x0, 0(s0)"
    ACCESS 0,  3, "lh x0, 0(s0)"
    ACCESS 0,  5, "lw x0, 0(s0)"
    ACCESS 0,  7, "lhu x0, 0(s0)"
    ACCESS 0,  9, "cbo.clean (s0)"          // hit in the D$
    ACCESS 0, 11, "cbo.flush (s0)"
    ACCESS 0, 13, "cbo.clean (s0)"          // miss
    ACCESS 0, 15, "lw x0, 0(s0)"
    ACCESS 0, 17, "cbo.inval (s0)"
    ACCESS 0, 19, "lw x0, 0(s0)"
    ACCESS 7, 21, "cbo.zero (s0)"
    ACCESS 7, 23, "sw zero, 0(s0)"
    ACCESS 7, 25, "amoadd.w x0, zero, (s0)"
    ACCESS 5, 27, "lr.w x0, (s0)"
    li s0, BOOTROM + 0xFC0                  // last cache block
    ACCESS 0, 29, "lw x0, 0(s0)"
    ACCESS 0, 31, "cbo.flush (s0)"
    ACCESS 7, 33, "sw zero, 0(s0)"
    SC_PASS
    j done
