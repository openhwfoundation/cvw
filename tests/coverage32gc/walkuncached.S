///////////////////////////////////////////
// walkuncached.S
//
// Written: David_Harris@hmc.edu 25 December 2026
//
// Purpose: An uncached load asks for the bus while the IFU's line fill holds it (buscachefsm.sv: BusRW with
//          HREADY = 0 in ADR_PHASE).  The IFU and LSU normally ask in the same cycle, but this load misses in the
//          DTLB, so its request comes only after a page table walk whose PTE is in the D$.  The load is swept
//          across the 16 words of a fresh I$ line, so that at some position the next line's fill starts first.
//          Sv32 with 4 MiB pages, supervisor mode.  The load reads mtimecmp from the CLINT.
//          Self-checking: failure index = position of the load + 1, or 0xF0 for a trap.
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

.option norelax                 // linker relaxation would change the alignment
#include "WALLY-init-lib.h"
#include "WALLY-selfcheck.h"
.align 2
.option norvc

#define MTIMECMP 0x02004000
#define VALUE    0x12345678

.macro ATTEMPT k
    li s3, 0
    sfence.vma                  // the load misses in the DTLB
    .balign 64
    .rept \k
    nop
    .endr
    lw s3, 0(s1)
    .rept 31 - \k               // the next line has never been fetched
    nop
    .endr
    SC_CHECK_EQ s3, s2, \k+1
.endm

main:
    SC_STRICT_TRAPS
    li s1, MTIMECMP
    li s2, VALUE
    li t0, -1
    sw t0, 4(s1)                // no timer interrupt
    sw s2, 0(s1)
    la t0, roottable
    srli t0, t0, 12
    li t1, 0x80000000           // MODE = 1, Sv32
    or t0, t0, t1
    csrw satp, t0
    sfence.vma
    li a0, 1
    ecall                       // supervisor mode

    .set n, 0
    .rept 16
        ATTEMPT n
        .set n, n+1
    .endr

    li a0, 3
    ecall
    SC_PASS
    j done

.data
.p2align 12
roottable:                      // identity-mapped 4 MiB pages
    .fill 8, 4, 0
    .word 0x008000C7            // 0x02000000 (CLINT): V R W A D
    .fill 503, 4, 0
    .word 0x200000CF            // 0x80000000 (RAM): V R W X A D
    .fill 511, 4, 0
