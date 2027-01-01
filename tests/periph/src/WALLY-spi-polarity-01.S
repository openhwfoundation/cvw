///////////////////////////////////////////
// WALLY-spi-polarity-01.S
//
// Written: David_Harris@hmc.edu 29 December 2026
//
// Purpose: SPI clock polarity changed while CS is inactive for delay1.intercs, as a driver does between two devices
//          with different modes.  sckmode goes from 1 to 3 and a frame is written at once.  The write must work at any
//          time in the delay, also in its last half SCK period, so it is swept over the whole delay.  If SCK is not yet
//          at its new inactive level when the frame starts, the first edge is lost and the received byte is wrong.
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

.equ SWEEP, 320                     // nops, longer than the delays below
.equ STEP,  5                       // shorter than half an SCK period, 16 cycles at sckdiv = 15

// POLARITY delay0, csmode: append the number of wrong bytes to the signature.  The first frame is sent with \csmode;
// then csmode returns to AUTO, which releases a held CS.
.macro POLARITY delay0, csmode
    SPIW SPI_DELAY0, \delay0
    li s1, 0                        // nops before the writes
    li s2, 0                        // wrong bytes
1:
    SPIW SPI_SCKMODE, 1             // pol = 0, pha = 1
    SPIW SPI_CSMODE, \csmode
    DELAY 400                       // earlier delays run out
    SPIW SPI_TXDATA, 0xA4
    WAIT_RX 0
    SPIR SPI_RXDATA
    SPIW SPI_CSMODE, 0
    mv a0, s1
    jal ra, spi_nops
    SPIW SPI_SCKMODE, 3             // pol = 1, pha = 1
    SPIW SPI_TXDATA, 0xC5
    WAIT_RX 0
    SPIR SPI_RXDATA
    addi t2, t2, -0xC5
    snez t2, t2
    add s2, s2, t2
    addi s1, s1, STEP
    li t2, SWEEP
    blt s1, t2, 1b
    SIGRE s2, 0
.endm

INIT_TESTS

TRAP_HANDLER m

EXPECT_BEGIN

    li s0, SPI
    SPIW SPI_SCKDIV, 15
    SPIW SPI_FMT, FMT_LEN8
    SPIW SPI_DELAY1, 4              // intercs = 4: 128 cycles, so the sweep starts before its end

    POLARITY 0x00010000, 0          // 0: AUTO, sckcs = 1
    POLARITY 0x00000000, 0          // 1: AUTO, sckcs = 0
    POLARITY 0x00000000, 2          // 2: HOLD, CS released by writing csmode

    SPIW SPI_SCKMODE, 0
    SPIW SPI_SCKDIV, 3
    SPIW SPI_DELAY0, 0x00010001
    SPIW SPI_DELAY1, 0x00000001
    SPIW SPI_RXMARK, 0

END_TESTS

SPI_HELPERS

TEST_STACK_AND_DATA

EXPECT_END
