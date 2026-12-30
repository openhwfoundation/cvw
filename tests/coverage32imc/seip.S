///////////////////////////////////////////
// seip.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: Without supervisor mode, mip.SEIP is read-only 0 even while the PLIC raises the interrupt of its second
//          context (csri.sv: MIP_REGW, PR 2224).  The UART transmitter interrupt is enabled for both contexts and
//          mip.MEIP shows that it is pending.  No interrupt is enabled in the core.
//          Adapted from the program by Juhyeong Kim in PR 2224.
//          Self-checking: failure index = 1 MEIP, 2 SEIP.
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

#define PLIC 0x0C000000
#define UART 0x10000000

main:
    csrw mie, zero
    li t0, UART
    li t1, 2
    sb t1, 1(t0)                        // interrupt while the transmit register is empty
    li t0, PLIC
    li t1, 1
    sw t1, 40(t0)                       // priority of source 10, the UART
    li t1, 1 << 10
    li t0, PLIC + 0x2000
    sw t1, 0(t0)                        // enable it for context 0 (M)
    sw t1, 0x80(t0)                     // and context 1 (S)
    li t2, 200
1:  addi t2, t2, -1
    bnez t2, 1b
    csrr s2, mip
    sw zero, 0(t0)                      // disable both
    sw zero, 0x80(t0)
    srli t2, s2, 11
    andi t2, t2, 1
    li t3, 1
    SC_CHECK_EQ t2, t3, 1
    srli t2, s2, 9
    andi t2, t2, 1
    SC_CHECK_EQ t2, zero, 2
    SC_PASS
    j done
