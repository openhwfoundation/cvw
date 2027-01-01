///////////////////////////////////////////
// WALLY-spi-midxfer-01.S
//
// Purpose: SPI register writes while a frame is in flight, as drivers make them.  FE310-G002 19.1:
//          "Hardware interlocks ensure that the current transfer completes before mode transitions
//          and control register updates take effect."  csid, csdef, csmode, sckmode and sckdiv are held
//          until the frame ends; fmt is not, except for dir.  The test makes writes that a driver makes
//          between transfers:
//          1. sckdiv rewritten with its current value during frames (spi-sifive writes sckdiv for
//             every transfer).
//          2. fmt rewritten with its current value during frames.
//          3. The spi-sifive sequence: a transmit-only transfer (dir = Tx) whose completion is
//             ip.txwm with txmark = 1, which is set while the last frame is still shifting; the next
//             transfer then writes sckdiv and fmt (dir = Rx) at once.  The frame in flight belongs to
//             the transmit-only transfer, so it must not appear in the receive FIFO.
//          4. The spi-sifive sequence for two devices: the last frame for device 0 is still shifting when
//             the message to device 1 writes csdef, csid, sckmode, csmode, and sckdiv.  Loopback shows the
//             clock settings; the testbench checks that the chip selects do not change during a frame.
//          5. sckmode written during a frame while more frames wait.  The next frame must start from the new
//             inactive level of SCK, also with the shortest delays; otherwise its first edge is lost.
//          6. A delay lowered while it is counted ends soon, rather than after the counter wraps.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
///////////////////////////////////////////

#include "WALLY-TEST-LIB.h"
#include "WALLY-spi.h"

// NEWMODE div, intercs, mode0, mode1: three frames, with sckmode changed at each of SWEEP times.  Append the number of
// wrong bytes to the signature.
.equ SWEEP, 48                      // nops, about three frames at sckdiv = 0
.macro NEWMODE div, intercs, mode0, mode1
    SPIW SPI_SCKDIV, \div
    SPIW SPI_DELAY1, \intercs
    li s1, 0                        // nops before the write
    li s2, 0                        // wrong bytes
1:
    SPIW SPI_SCKMODE, \mode0
    DELAY 60
    li s3, 0xA5
    li s4, 0xC5
    li s5, 0x3C
    li s6, \mode1
    mv a0, s1
    sw s3, SPI_TXDATA(s0)
    sw s4, SPI_TXDATA(s0)
    sw s5, SPI_TXDATA(s0)
    jal ra, spi_nops
    sw s6, SPI_SCKMODE(s0)
    WAIT_RX 2
.irp sent, s3, s4, s5
    SPIR SPI_RXDATA
    xor t2, t2, \sent
    snez t2, t2
    add s2, s2, t2
.endr
    addi s1, s1, 1
    li t2, SWEEP
    blt s1, t2, 1b
    SIGRE s2, 0
.endm

// SHORTEN reg, long, short, csmode: two frames, with a delay of 64 SCK periods lowered to 1 while it is counted
.macro SHORTEN reg, long, short, csmode
    SPIW SPI_CSMODE, \csmode
    SPIW \reg, \long
    SPIW SPI_TXDATA, 0x5A
    SPIW SPI_TXDATA, 0x96
    DELAY 200                       // the delay takes 512 cycles, and a frame 64
    SPIW \reg, \short
    DELAY 400
    CHKE SPI_RXDATA, 0x5A
    CHKE SPI_RXDATA, 0x96
    CHKFLAG SPI_RXDATA, 1
    SPIW SPI_CSMODE, 0
    DELAY 100
.endm

INIT_TESTS

TRAP_HANDLER m

EXPECT_BEGIN

    li s0, SPI

// ---------------- 1. sckdiv rewritten with the same value during frames ----------------
    SPIW SPI_SCKDIV, 7
    SPIW SPI_TXDATA, 0xC6
    SPIW SPI_TXDATA, 0x39
    SPIW SPI_TXDATA, 0xA5
    li s1, 40
1:
    SPIW SPI_SCKDIV, 7
    DELAY 23
    addi s1, s1, -1
    bnez s1, 1b
    WAIT_RX 2
    CHKE SPI_RXDATA, 0xC6
    CHKE SPI_RXDATA, 0x39
    CHKE SPI_RXDATA, 0xA5
    CHKFLAG SPI_RXDATA, 1

// ---------------- 2. fmt rewritten with the same value during frames ----------------
    SPIW SPI_TXDATA, 0x1E
    SPIW SPI_TXDATA, 0xE1
    li s1, 40
2:
    SPIW SPI_FMT, FMT_LEN8
    DELAY 17
    addi s1, s1, -1
    bnez s1, 2b
    WAIT_RX 1
    CHKE SPI_RXDATA, 0x1E
    CHKE SPI_RXDATA, 0xE1
    CHKFLAG SPI_RXDATA, 1
    SPIW SPI_RXMARK, 0

// ---------------- 3. spi-sifive: tx-only transfer, then a full-duplex transfer at once ----------------
    SPIW SPI_TXMARK, 1
    SPIW SPI_FMT, (FMT_LEN8 | FMT_DIR_TX)
    SPIW SPI_TXDATA, 0x51
    SPIW SPI_TXDATA, 0x00
    SPIW SPI_TXDATA, 0xFE
    WAIT_IP 1, 1                    // "transmission complete" for a tx-only transfer
    SPIW SPI_SCKDIV, 7              // sifive_spi_prep_transfer
    SPIW SPI_FMT, FMT_LEN8
    SPIW SPI_TXDATA, 0xFF
    SPIW SPI_TXDATA, 0xFF
    SPIW SPI_RXMARK, 1
    WAIT_IP 2, 2
    CHKE SPI_RXDATA, 0xFF
    CHKE SPI_RXDATA, 0xFF
    DELAY 400
    CHKFLAG SPI_RXDATA, 1           // nothing else was received

// ---------------- 4. spi-sifive: a message to device 1 while the last frame for device 0 is sent ----------------
    DELAY 400
.irp wait, 1, 20, 45, 70, 95, 120, 400
    SPIW SPI_SCKMODE, 0
    SPIW SPI_CSID, 0
    SPIW SPI_SCKDIV, 7              // a frame takes 128 cycles
    SPIW SPI_CSMODE, 2
    SPIW SPI_TXDATA, 0xA5
    WAIT_IP 1, 1                    // ip.txwm: the frame has left the transmit FIFO
    DELAY \wait
    SPIW SPI_CSMODE, 0              // sifive_spi_set_cs
    SPIW SPI_CSDEF, 0xF             // sifive_spi_prepare_message
    SPIW SPI_CSID, 1
    SPIW SPI_SCKMODE, 1
    SPIW SPI_CSMODE, 2              // sifive_spi_set_cs
    SPIW SPI_SCKDIV, 1              // sifive_spi_prep_transfer
    SPIW SPI_TXDATA, 0x3C
    WAIT_RX 1
    CHKE SPI_RXDATA, 0xA5
    CHKE SPI_RXDATA, 0x3C
    CHKFLAG SPI_RXDATA, 1
    SPIW SPI_CSMODE, 0
    DELAY 100
.endr
    SPIW SPI_SCKMODE, 0
    SPIW SPI_CSID, 0
    SPIW SPI_TXMARK, 0

// ---------------- 5. sckmode written during a frame while more frames wait ----------------
    SPIW SPI_DELAY0, 0
.irp div, 0, 1, 2
.irp intercs, 0, 1
    NEWMODE \div, \intercs, 0, 3
    NEWMODE \div, \intercs, 1, 3
    NEWMODE \div, \intercs, 2, 1
    NEWMODE \div, \intercs, 3, 1
.endr
.endr
    SPIW SPI_SCKMODE, 0
    SPIW SPI_RXMARK, 0
    SPIW SPI_SCKDIV, 3
    SPIW SPI_DELAY0, 0x00010001
    SPIW SPI_DELAY1, 0x00000001

// ---------------- 6. A delay lowered while it is counted ----------------
    SHORTEN SPI_DELAY0, 0x00010040, 0x00010001, 0   // cssck
    SHORTEN SPI_DELAY0, 0x00400001, 0x00010001, 0   // sckcs
    SHORTEN SPI_DELAY1, 0x00000040, 0x00000001, 0   // intercs
    SHORTEN SPI_DELAY1, 0x00400001, 0x00010001, 2   // interxfr
    SPIW SPI_DELAY1, 0x00000001

END_TESTS

SPI_HELPERS

TEST_STACK_AND_DATA

EXPECT_END
