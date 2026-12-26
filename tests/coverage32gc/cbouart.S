///////////////////////////////////////////
// cbouart.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: rv32gc: cbo.clean, cbo.flush, and cbo.inval to the UART are permitted although it is byte-only.  The UART
//          fills only 8 bytes of its cache block, so the ISA leaves their behavior UNSPECIFIED, and ImperasDV raises an
//          access fault.  Separate from cboperiph.S so that only the UART runs without lockstep.  M mode; PMP allows
//          everything.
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

.option norvc

// the instruction must not trap
.macro NOTRAP index, insn
    csrw mcause, zero
    \insn
    csrr t3, mcause
    SC_CHECK_EQ t3, zero, \index
.endm

main:
    li s0, 0x10000000                       // UART
    NOTRAP 1, "cbo.clean (s0)"
    NOTRAP 2, "cbo.flush (s0)"
    NOTRAP 3, "cbo.inval (s0)"
    SC_PASS
    j done
