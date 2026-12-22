///////////////////////////////////////////
// nanpayload.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: Payload of a NaN result.  When IEEE754 = 1 (ieee754_rv64gc), an operation with a NaN operand returns that
//          operand as a quiet NaN (IEEE 754-2019 6.2.3); X has priority over Y, and Y over Z.  When IEEE754 = 0, it
//          returns the canonical NaN.  The test finds out from fadd.s which one the hardware does, and expects it of
//          every operation.  The divides and square roots right behind the load of their operand take it from the
//          forwarding path in the cycle they start.  The sign of the NaN is not checked: IEEE 754 does not specify it.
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

// NaNs with payloads.  The signaling versions have the quiet bit clear.
#define SX_Q  0x7fd2345a
#define SX_S  0x7f92345a
#define SY_Q  0x7fcabcde
#define SZ_Q  0x7fd55555
#define SCAN  0x7fc00000
#define DX_Q  0x7ffa468b40000000                // SX_Q converted to double
#define DY_Q  0x7ff8123456789abc
#define DCAN  0x7ff8000000000000

// CHKS, CHKD freg, payload NaN, index: check a single or double result, apart from its sign
.macro CHKS f, nan, index
    fmv.x.w t2, \f
    li t3, 0x7fffffff
    and t2, t2, t3
    li t3, \nan
    bnez s1, 8f
    li t3, SCAN
8:  SC_CHECK_EQ t2, t3, \index
.endm

.macro CHKD f, nan, index
    fmv.x.d t2, \f
    slli t2, t2, 1
    srli t2, t2, 1
    li t3, \nan
    bnez s1, 8f
    li t3, DCAN
8:  SC_CHECK_EQ t2, t3, \index
.endm

.macro NOPS n
    .rept \n
    nop
    .endr
.endm

main:
    li t0, 0x2000
    csrs mstatus, t0                            // FP on
    la s0, vals
    flw fs0, 0(s0)                              // X quiet NaN
    flw fs1, 4(s0)                              // X signaling NaN
    flw fs2, 8(s0)                              // Y NaN
    flw fs3, 12(s0)                             // Z NaN
    flw fs4, 16(s0)                             // 3.0
    fld fs5, 24(s0)                             // X NaN, double
    fld fs6, 32(s0)                             // Y NaN, double
    fld fs7, 40(s0)                             // 3.0, double

    li s1, 1                                    // s1 = 1: expect payloads
    fadd.s ft0, fs0, fs4
    fmv.x.w t0, ft0
    li t1, SCAN
    bne t0, t1, addmul
    li s1, 0                                    // s1 = 0: expect canonical NaNs

addmul:
    CHKS ft0, SX_Q, 1
    fadd.s ft0, fs1, fs4
    CHKS ft0, SX_Q, 2
    fsub.s ft0, fs4, fs2
    CHKS ft0, SY_Q, 3
    fmul.s ft0, fs0, fs2
    CHKS ft0, SX_Q, 4
    fmadd.s ft0, fs4, fs4, fs3
    CHKS ft0, SZ_Q, 5
    fmadd.s ft0, fs4, fs2, fs3
    CHKS ft0, SY_Q, 6
    fadd.d ft0, fs5, fs7
    CHKD ft0, DX_Q, 7

    // Divide and square root: operand long in the register file, then forwarded from W and stalled for the load
    fdiv.s ft0, fs0, fs4
    CHKS ft0, SX_Q, 10
    fdiv.s ft0, fs4, fs2
    CHKS ft0, SY_Q, 11
    fsqrt.s ft0, fs1
    CHKS ft0, SX_Q, 12
    fdiv.d ft0, fs7, fs6
    CHKD ft0, DY_Q, 13
    .irp gap, 0, 1, 2, 3
    fmv.w.x ft1, zero
    fmv.w.x ft2, zero
    fmv.d.x ft3, zero
    NOPS 10
    flw ft1, 0(s0)
    NOPS \gap
    fdiv.s ft0, ft1, fs4                        // X forwarded
    CHKS ft0, SX_Q, 20+\gap
    flw ft2, 8(s0)
    NOPS \gap
    fdiv.s ft0, fs4, ft2                        // Y forwarded
    CHKS ft0, SY_Q, 24+\gap
    fmv.w.x ft1, zero
    NOPS 10
    flw ft1, 4(s0)
    NOPS \gap
    fsqrt.s ft0, ft1
    CHKS ft0, SX_Q, 28+\gap
    fld ft3, 24(s0)
    NOPS \gap
    fdiv.d ft0, ft3, fs7
    CHKD ft0, DX_Q, 32+\gap
    .endr

    // Minimum and maximum
    fmin.s ft0, fs0, fs2
    CHKS ft0, SX_Q, 40
    fmax.s ft0, fs1, fs2
    CHKS ft0, SX_Q, 41
    fminm.s ft0, fs0, fs4
    CHKS ft0, SX_Q, 42
    fminm.s ft0, fs4, fs2
    CHKS ft0, SY_Q, 43
    fmaxm.s ft0, fs4, fs2
    CHKS ft0, SY_Q, 44
    fmaxm.d ft0, fs7, fs6
    CHKD ft0, DY_Q, 45

    // Round to integer
    fround.s ft0, fs0
    CHKS ft0, SX_Q, 50
    froundnx.s ft0, fs1
    CHKS ft0, SX_Q, 51
    fround.d ft0, fs6
    CHKD ft0, DY_Q, 52

    // Convert between formats: keep the most significant bits of the payload
    fcvt.d.s ft0, fs0
    CHKD ft0, DX_Q, 60
    fcvt.s.d ft0, fs5
    CHKS ft0, SX_Q, 61

    // An invalid operation without a NaN operand returns the canonical NaN
    fsub.s ft0, fs4, fs4
    fdiv.s ft0, ft0, ft0                        // 0/0
    CHKS ft0, SCAN, 70

    SC_PASS
    j done

.data
.align 3
vals:
    .word SX_Q, SX_S, SY_Q, SZ_Q, 0x40400000, 0
    .dword DX_Q, DY_Q, 0x4008000000000000
