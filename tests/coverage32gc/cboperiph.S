///////////////////////////////////////////
// cboperiph.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: rv32gc: cbo.clean, cbo.flush, and cbo.inval to the peripherals.  They are permitted wherever loads or stores are,
//          whatever access size the peripheral takes, and change nothing there.  M mode; PMP allows everything.
//          The UART fills only 8 bytes of its cache block, so there the ISA leaves the behavior UNSPECIFIED.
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

#define MTIMECMP 0x02004000

.option norvc

// NOTRAP index, instruction: the instruction must not trap
.macro NOTRAP index, insn
    csrw mcause, zero
    \insn
    csrr t3, mcause
    SC_CHECK_EQ t3, zero, \index
.endm

.macro CBOS adr, index
    li s0, \adr
    NOTRAP \index,   "cbo.clean (s0)"
    NOTRAP \index+1, "cbo.flush (s0)"
    NOTRAP \index+2, "cbo.inval (s0)"
.endm

main:
    li s2, MTIMECMP
    li s3, 0x7abcdef0
    sw s3, 0(s2)
    CBOS MTIMECMP,    1                     // CLINT
    lw t3, 0(s2)
    SC_CHECK_EQ t3, s3, 9                   // the register is unchanged
    CBOS 0x0C000000, 10                     // PLIC (word only)
    CBOS 0x10000000, 20                     // UART (byte only)
    CBOS 0x10020000, 30                     // PWM (word only)
    CBOS 0x10040000, 40                     // SPI (word only)
    CBOS 0x10060000, 50                     // GPIO (word only)
    SC_PASS
    j done
