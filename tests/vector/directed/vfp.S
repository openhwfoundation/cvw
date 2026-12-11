// vfp.S
// Directed test of vector FP legality and empty reductions for rv64gcv (VLEN = 256, Zvfh).
// Illegal instructions trap to a handler that counts them in s1 and skips them.
// tohost = 1 on pass, (case << 1) | 1 on the first failing case.
// Run: tests/vector/directed/run vfp
//
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

#define FAIL(n) li a7, n; j fail

.section .text.init
.globl rvtest_entry_point
rvtest_entry_point:
    la      t0, trap
    csrw    mtvec, t0
    li      t0, (1 << 9) | (1 << 13)    // mstatus.VS = mstatus.FS = initial
    csrs    mstatus, t0
    li      s1, 0

// s1 must equal traps (illegal instructions so far)
.macro TRAPS traps, case
    li      a1, \traps
    beq     s1, a1, 1f
    FAIL(\case)
1:
.endm

// element 0 of register vreg must equal value
.macro CHECK vreg, value, case
    li      t0, 4
    vsetvli x0, t0, e64, m1, tu, mu
    vmv.x.s a0, \vreg
    li      a1, \value
    beq     a0, a1, 1f
    FAIL(\case)
1:
.endm

    // case 1: vector FP is illegal when mstatus.FS is off
    li      t0, 4
    vsetvli x0, t0, e32, m1, tu, mu
    li      t0, (3 << 13)
    csrc    mstatus, t0
    vfadd.vv v8, v16, v24
    vfmv.v.f v8, f0
    li      t0, (1 << 13)
    csrs    mstatus, t0
    TRAPS   2, 1

    // case 2: SEW = 8 is not an FP width
    li      t0, 4
    vsetvli x0, t0, e8, m1, tu, mu
    vfadd.vv v8, v16, v24
    vfmv.f.s f1, v8
    TRAPS   4, 2

    // case 3: SEW = 8 integers convert to and from half precision
    vfwcvt.f.x.v  v8, v16
    vfncvt.x.f.w  v8, v16
    TRAPS   4, 3

    // case 4: SEW = 16 is half precision (Zvfh)
    li      t0, 4
    vsetvli x0, t0, e16, m1, tu, mu
    vfadd.vv v8, v16, v24
    TRAPS   4, 4

    // e64 sources: v16 = 1.0, v24 = 2.0, vd v8 = 0x50
    li      t0, 4
    vsetvli x0, t0, e64, m1, tu, mu
    li      t1, 0x3FF0000000000000
    vmv.v.x v16, t1
    li      t1, 0x4000000000000000
    vmv.v.x v24, t1

    // case 5-6: every element masked, so the reduction writes vs1[0]
    li      t1, 0x50
    vmv.v.x v8, t1
    vmv.v.i v0, 0
    vfredusum.vs v8, v16, v24, v0.t
    CHECK   v8, 0x4000000000000000, 5
    li      t1, 0x50
    vmv.v.x v8, t1
    vfredmax.vs  v8, v16, v24, v0.t
    CHECK   v8, 0x4000000000000000, 6

    // case 7: one active element, 2.0 + 1.0
    li      t1, 0x50
    vmv.v.x v8, t1
    vmv.v.i v0, 2
    vfredusum.vs v8, v16, v24, v0.t
    CHECK   v8, 0x4008000000000000, 7

    // case 8: vl = 0 leaves vd
    li      t1, 0x50
    vmv.v.x v8, t1
    vsetivli x0, 0, e64, m1, tu, mu
    vfredusum.vs v8, v16, v24
    CHECK   v8, 0x50, 8

    TRAPS   4, 9

    li      a7, 0
pass:
    li      t0, 1
    j       write_tohost
fail:
    slli    t0, a7, 1
    ori     t0, t0, 1
write_tohost:
    la      t1, tohost
    sd      t0, 0(t1)
1:  j       1b

// count the illegal instruction and skip it
.align 2
trap:
    addi    s1, s1, 1
    csrr    t5, mepc
    addi    t5, t5, 4
    csrw    mepc, t5
    mret

.section .tohost, "aw", @progbits
.align 6
.globl tohost
tohost: .dword 0
.align 6
.globl fromhost
fromhost: .dword 0
