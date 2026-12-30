///////////////////////////////////////////
// WALLY-uart-thre-01.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: UART INTR and a THR write (PC16550D datasheet, Table IV): writing THR clears the THRE interrupt, so with the
//          interrupt enabled and already acknowledged through IIR, the write must not raise INTR.  The PLIC latches
//          even a one-cycle pulse as a pending interrupt.  In 16450 mode and FIFO mode.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

#include "WALLY-TEST-LIB.h"
#include "WALLY-uart.h"

// Append the PLIC pending bit of the UART to the signature.
.macro CHK_PENDING
    li t3, PLIC_PENDING0
    lw t2, 0(t3)
    srli t2, t2, UART_IRQ
    andi t2, t2, 1
    SIGR t2
.endm

// Take the THRE interrupt that is pending, then write THR while the transmitter is busy (FIFOs off) or its FIFO is
// empty (FIFOs on).
.macro THRE_WRITE
    CHKM UART_IIR, 0x0F             // 0x02: THRE; the read acknowledges it
    li t3, PLIC_CLAIM0
    lw t2, 0(t3)                    // claim and complete
    sw t2, 0(t3)
    SIGR t2                         // 10: the UART
    CHKM UART_IIR, 0x0F             // 0x01: no interrupt
    CHK_PENDING                     // 0
    UW UART_THR, 0x42
    CHKM UART_IIR, 0x0F             // 0x01: no interrupt
    CHK_PENDING                     // 0: INTR did not pulse
    CHKM UART_IIR, 0x0F             // 0x01: still no interrupt
.endm

INIT_TESTS

TRAP_HANDLER m

    li s0, UART
    jal ra, uart_quiesce
    li a0, 2
    jal ra, uart_set_divisor
    jal ra, uart_calibrate
    li a0, 0x40                     // a character lasts much longer than the checks
    jal ra, uart_set_divisor

// The UART is PLIC source 10.
    li t3, 0x0C000028
    li t2, 1
    sw t2, 0(t3)                    // UART priority 1
    li t3, 0x0C200000
    sw zero, 0(t3)                  // threshold 0
    li t3, 0x0C002000
    li t2, (1 << UART_IRQ)
    sw t2, 0(t3)                    // enable only the UART for machine mode
    li t3, PLIC_CLAIM0
    lw t2, 0(t3)                    // claim and complete anything pending
    sw t2, 0(t3)

// ---------------- FIFOs off: the first character moves to the shift register, which empties THR ----------------
    UW UART_THR, 0x41
    WAIT_LSR 0x60, 0x20             // THRE = 1, TEMT = 0
    UW UART_IER, 0x02
    THRE_WRITE                      // 0-6
    UW UART_IER, 0x00
    WAIT_LSR 0x40, 0x40
    UR UART_RBR
    li t3, PLIC_CLAIM0
    lw t2, 0(t3)
    sw t2, 0(t3)

// ---------------- FIFOs on ----------------
    UW UART_FCR, 0x07
    UW UART_IER, 0x02
    THRE_WRITE                      // 7-13
    UW UART_IER, 0x00
    WAIT_LSR 0x40, 0x40
    li t3, PLIC_CLAIM0
    lw t2, 0(t3)
    sw t2, 0(t3)
    li t3, 0x0C002000
    sw zero, 0(t3)
    li t3, 0x0C000028
    sw zero, 0(t3)

    jal ra, uart_quiesce

END_TESTS

UART_HELPERS

TEST_STACK_AND_DATA

.align REGSHIFT
expected_signature:
WORD 0x02, 10, 0x01, 0, 0x01, 0, 0x01                   // 0: FIFOs off
WORD 0x02, 10, 0x01, 0, 0x01, 0, 0x01                   // 7: FIFOs on
WORD 0x0B                                               // 14: ecall from test termination
expected_signature_end:
