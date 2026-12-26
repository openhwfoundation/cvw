///////////////////////////////////////////
// novmcsr.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: CSR bits that depend on virtual memory.  When satp.MODE is read-only 0, mstatus.TVM, MXR, and SUM are
//          read-only 0, and so are medeleg bits 12, 13, and 15, because page faults cannot occur.  When satp.MODE is
//          writable, all of them are writable.  Runs on nocache_rv64gc (S mode, no virtual memory) and rv64gc.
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
    li s0, (1 << 20) | (1 << 19) | (1 << 18)    // mstatus.TVM, MXR, SUM
    li s1, (1 << 15) | (1 << 13) | (1 << 12)    // medeleg: page faults
    mv s2, s0                                   // expected values with virtual memory
    mv s3, s1
    li t0, 8 << 60                              // satp.MODE = Sv39; M mode does not translate
    csrw satp, t0
    csrr t1, satp
    csrw satp, zero
    bnez t1, check
    li s2, 0                                    // expected values without virtual memory
    li s3, 0

check:
    csrs mstatus, s0
    csrr t2, mstatus
    csrc mstatus, s0
    and t2, t2, s0
    SC_CHECK_EQ t2, s2, 1

    csrs medeleg, s1
    csrr t2, medeleg
    csrw medeleg, zero
    and t2, t2, s1
    SC_CHECK_EQ t2, s3, 2

    csrs medeleg, 1 << 2                        // other causes stay delegable: illegal instruction
    csrr t2, medeleg
    csrw medeleg, zero
    li t3, 1 << 2
    SC_CHECK_EQ t2, t3, 3

    li t0, (1 << 60) | 1                        // a write of a reserved satp.MODE has no effect
    csrw satp, t0
    csrr t2, satp
    SC_CHECK_EQ t2, zero, 4

    SC_PASS
    j done
