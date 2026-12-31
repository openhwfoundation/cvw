///////////////////////////////////////////
// novmmedeleg.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: medeleg bits 12, 13, and 15 (page faults) are read-only 0 without virtual memory, where page faults cannot
//          occur, and writable with it.  Runs on nocache_rv64gc (S mode, no virtual memory) and rv64gc.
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
    li s1, (1 << 15) | (1 << 13) | (1 << 12)    // medeleg: page faults
    mv s3, s1                                   // expected value with virtual memory
    li t0, 8 << 60                              // satp.MODE = Sv39; M mode does not translate
    csrw satp, t0
    csrr t1, satp
    csrw satp, zero
    bnez t1, check
    li s3, 0                                    // expected value without virtual memory

check:
    csrs medeleg, s1
    csrr t2, medeleg
    csrw medeleg, zero
    and t2, t2, s1
    SC_CHECK_EQ t2, s3, 1

    csrs medeleg, 1 << 2                        // other causes stay delegable: illegal instruction
    csrr t2, medeleg
    csrw medeleg, zero
    li t3, 1 << 2
    SC_CHECK_EQ t2, t3, 2

    SC_PASS
    j done
