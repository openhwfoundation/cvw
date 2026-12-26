///////////////////////////////////////////
// WALLY-spi-intercs-01.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: SPI delay1.intercs, the minimum time that CS is inactive between frames (FE310-G002 19.9).  Two frames are
//          sent back to back with intercs = 1 and again with intercs = 100.  At sckdiv = 3 an SCK period is 8 cycles, so
//          the longer delay must postpone the end of the second frame by hundreds of cycles, however CS was released:
//          at the end of a frame in AUTO mode with sckcs = 1 or 0, or by writing csmode after HOLD.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

#include "WALLY-TEST-LIB.h"
#include "WALLY-spi.h"

// SECOND_FRAME delay0, csmode, intercs, reg: \reg = cycles from writing the second frame until it is received, with
// intercs as given.  The first frame is sent with \csmode; then csmode returns to AUTO, which releases a held CS.
.macro SECOND_FRAME delay0, csmode, intercs, reg
    SPIW SPI_DELAY0, \delay0
    SPIW SPI_DELAY1, \intercs
    SPIW SPI_CSMODE, \csmode
    DELAY 2000                      // earlier delays run out
    SPIW SPI_TXDATA, 0x55
    WAIT_RX 0
    SPIR SPI_RXDATA
    SPIW SPI_CSMODE, 0
    csrr \reg, mcycle
    SPIW SPI_TXDATA, 0xAA
    WAIT_RX 0
    csrr t2, mcycle
    sub \reg, t2, \reg
    SPIR SPI_RXDATA
.endm

// INTERCS delay0, csmode: append 1 to the signature if intercs = 100 delays the second frame.
.macro INTERCS delay0, csmode
    SECOND_FRAME \delay0, \csmode, 1, s2
    SECOND_FRAME \delay0, \csmode, 100, s3
    addi s2, s2, 400
    slt t2, s2, s3
    SIGRE t2, 1
.endm

INIT_TESTS

TRAP_HANDLER m

EXPECT_BEGIN

    li s0, SPI
    SPIW SPI_SCKDIV, 3
    SPIW SPI_FMT, FMT_LEN8

    INTERCS 0x00010001, 0           // 0: AUTO, sckcs = 1
    INTERCS 0x00000001, 0           // 1: AUTO, sckcs = 0
    INTERCS 0x00010001, 2           // 2: HOLD, CS released by writing csmode

    SPIW SPI_DELAY0, 0x00010001
    SPIW SPI_DELAY1, 0x00000001
    SPIW SPI_RXMARK, 0

END_TESTS

SPI_HELPERS

TEST_STACK_AND_DATA

EXPECT_END
