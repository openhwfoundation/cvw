///////////////////////////////////////////
// hypervisorMPRVEnvcfg.S
//
// Written: David_Harris@hmc.edu 22 December 2026
//
// Purpose: An M-mode load with mstatus.MPRV = 1, MPV = 1, and MPP = S translates as VS-mode, so it obeys henvcfg.ADUE
//          and henvcfg.PBMTE, not menvcfg.  With both set in menvcfg and clear in henvcfg, a load from a page with
//          A = 0 and a load from a page with PBMT = NC (a reserved encoding when PBMTE = 0) must page fault, and
//          hardware must not set A.  The same loads made in VS-mode are the control.  hgatp is Bare.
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

.equ CSR_VSATP,   0x280
.equ CSR_HENVCFG, 0x60A
.equ CSR_HGATP,   0x680

#define PPN80000000   ((0x80000000 >> 12) << 10)
#define VS_ACCESS     ((1 << 39) | (1 << 17) | (1 << 11))       // mstatus.MPV, MPRV, MPP = S
#define VS_MODE       ((1 << 39) | (1 << 11))                   // mstatus.MPV, MPP = S
#define ACCESS_MASK   ((1 << 39) | (1 << 17) | (3 << 11))
#define VA_A0         0x40000000                                // page with A = D = 0
#define VA_NC         0xC0000000                                // page with PBMT = NC

.option norvc

// VSLOAD, MPRVLOAD adr: load in VS-mode, or in M mode as VS-mode.  s1 = mcause of the load, or 0 if it completes.
.macro VSLOAD adr
    li s1, 0
    li s2, \adr
    la t1, 1f
    csrw mepc, t1
    li t1, ACCESS_MASK
    csrc mstatus, t1
    li t1, VS_MODE
    csrs mstatus, t1
    mret
1:  lw t2, 0(s2)
    ecall                               // back to M mode
.endm

.macro MPRVLOAD adr
    li s1, 0
    li s2, \adr
    li t1, ACCESS_MASK
    csrc mstatus, t1
    li t1, VS_ACCESS
    csrs mstatus, t1
    lw t2, 0(s2)
    li t1, ACCESS_MASK
    csrc mstatus, t1
.endm

main:
    csrr t0, misa
    andi t0, t0, 1 << 7                 // H
    bnez t0, start
    SC_PASS                             // no hypervisor extension: nothing to test
    j done

start:
    csrw mie, zero
    la t0, mtrap
    csrw mtvec, t0
    la s0, vsroot                       // gigapages, all to 0x80000000
    li t0, PPN80000000 | 0x0F           // VA_A0: XWRV
    sd t0, 8(s0)
    li t0, PPN80000000 | 0xCF           // program: DAXWRV
    sd t0, 16(s0)
    li t0, (1 << 61) | PPN80000000 | 0xCF // VA_NC
    sd t0, 24(s0)
    srli t1, s0, 12
    li t0, 8 << 60                      // Sv39
    or t0, t0, t1
    csrw CSR_VSATP, t0
    csrw CSR_HGATP, zero
    csrw satp, zero
    li t0, 3 << 61
    csrw menvcfg, t0                    // PBMTE = ADUE = 1
    csrw CSR_HENVCFG, zero              // PBMTE = ADUE = 0
    .word 0x22000073                    // hfence.vvma
    li s3, 13                           // load page fault

    VSLOAD VA_A0
    SC_CHECK_EQ s1, s3, 1
    VSLOAD VA_NC
    SC_CHECK_EQ s1, s3, 2

    MPRVLOAD VA_A0                      // henvcfg.ADUE = 0
    SC_CHECK_EQ s1, s3, 3
    ld t2, 8(s0)
    andi t2, t2, 0x40
    SC_CHECK_EQ t2, zero, 4             // A not written
    MPRVLOAD VA_NC                      // henvcfg.PBMTE = 0
    SC_CHECK_EQ s1, s3, 5

    li t0, 3 << 61
    csrw CSR_HENVCFG, t0                // now both loads complete
    .word 0x22000073
    MPRVLOAD VA_A0
    SC_CHECK_EQ s1, zero, 6
    MPRVLOAD VA_NC
    SC_CHECK_EQ s1, zero, 7

    la t0, trap_handler
    csrw mtvec, t0
    SC_PASS
    j done

// An ecall from VS-mode continues after it in M mode; any other trap is recorded and its instruction skipped.
.balign 64
mtrap:
    csrr t3, mepc
    addi t3, t3, 4
    csrw mepc, t3
    csrr t3, mcause
    li t4, 10
    beq t3, t4, 1f
    mv s1, t3
    mret
1:  li t4, ACCESS_MASK
    csrc mstatus, t4
    li t4, 3 << 11                      // MPP = M, MPV = 0
    csrs mstatus, t4
    mret

.data
.balign 4096
vsroot: .fill 512, 8, 0
