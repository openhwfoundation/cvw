///////////////////////////////////////////
// tlbModeChange.S
//
// Written: Flavien Solt (flaviens), from cvw issue #2231
//
// Purpose: After satp.MODE changes to a narrower mode, TLB entries of other addresses must not match
//
// A component of the CORE-V-WALLY configurable RISC-V project.
// https://github.com/openhwfoundation/cvw
//
// Copyright (C) 2021-26 Harvey Mudd College & Oklahoma State University
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
////////////////////////////////////////////////////////////////////////////////////////////////

// Entry 0 of both tables points to the table itself, so the walk of X ends at root[5] in Sv39, Sv48 and Sv57.
//   X          page 0 in all three modes
//   X + 2^39   page 1 in Sv48
//   X + 2^48   page 1 in Sv57
// Only satp.MODE changes.  The tables, the root and the ASID stay the same, so every load of X must read page 0.
// Page n holds n + 1, which is also its PPN[1:0].  The PPN of page 2 is the OR of the other two.  No PTE names page 2.
// Exit code: one decimal digit per round, the number of the page that the last load of X read.

#include "WALLY-init-lib.h"

#define X     0x5000                // VPN[0] = 5, the other VPN fields are 0
#define X_P39 0x8000005000          // X + 2^39
#define X_P48 0x1000000005000       // X + 2^48
#define SV39  0x8000100000000000    // MODE with ASID 1
#define SV48  0x9000100000000000
#define SV57  0xA000100000000000

// table[index] = PTE of the page at target
.macro PTE table, index, target, flags
    la t0, \target
    srli t0, t0, 2
    ori t0, t0, \flags
    la t1, \table
    sd t0, 8*\index(t1)
.endm

.macro MODE mode
    li t0, \mode
    or t0, t0, s1
    csrw satp, t0
.endm

// In mode wide, load X (if first = 1) and other.  Then change to mode narrow and load X.
.macro ROUND wide, first, other, narrow, fence
    MODE \wide
    sfence.vma
    li t1, X
  .if \first
    ld t2, 0(t1)
  .endif
    li t2, \other
    ld t2, 0(t2)
    MODE \narrow
  .if \fence
    sfence.vma
  .endif
    ld t1, 0(t1)
    addi t1, t1, -1
    li t0, 2
    beq t2, t0, 1f
    li t1, 9                        # the load of other did not read page 1
1:  li t0, 10
    mul s0, s0, t0
    add s0, s0, t1
.endm

main:
    PTE root, 0, root, 0x01         # V
    PTE root, 1, table, 0x01
    PTE root, 5, page0, 0xC7        # D A W R V
    PTE table, 0, table, 0x01
    PTE table, 5, page1, 0xC7
    la s1, root
    srli s1, s1, 12
    li s0, 0
    li a0, 1
    ecall                           # S mode

    ROUND SV48, 0, X_P39, SV39, 0
    ROUND SV48, 1, X_P39, SV39, 0
    ROUND SV57, 1, X_P48, SV39, 0
    ROUND SV57, 1, X_P48, SV48, 0
    ROUND SV48, 1, X_P39, SV39, 1   # control: sfence.vma after the change of mode

    slli s0, s0, 1
    ori s0, s0, 1                   # 1 = pass, otherwise (exit code << 1) | 1
    la t0, tohost
    sd s0, 0(t0)
    j self_loop

.data
.balign 0x4000
root:
    .fill 2, 8, 0
    .8byte 0x200000CF               # identity gigapage at 0x80000000 for the program, D A X W R V
    .fill 509, 8, 0
page0:
    .fill 512, 8, 1
page1:
    .fill 512, 8, 2
page2:
    .fill 512, 8, 3
table:
    .fill 512, 8, 0
