    # ctl32.s -- self-checking control + atomics test (base ISA + A, no compressed)
    # Failure convention (riscv-tests HTIF style): tohost = (test_number << 1) | 1
    # Pass: tohost = 1.  Any write to tohost ends the Wally run, so read the value.
    #
    # Test numbers:
    #   1-2   LR/SC success             3-4   second SC without LR fails
    #   5-6   SC to other address fails 7-10  AMO add / swap
    #   11    LR/SC retry loop x10
    #   20-27 six branch types, taken and not taken
    #   30-32 jal link, jalr link, jalr with offset
    #   40    far forward branch (~4 KB)   41 far backward branch (~4 KB)
    #   42    far jal (~70 KB)

    .macro CHECK rd, imm, n          # rd must equal imm
    li   gp, \n
    li   t6, \imm
    beq  \rd, t6, 1f
    j    fail
1:
    .endm

    .macro CHECKNZ rd, n             # rd must be nonzero
    li   gp, \n
    bnez \rd, 1f
    j    fail
1:
    .endm

    .macro CHECKR ra_, rb_, n        # two registers must be equal
    li   gp, \n
    beq  \ra_, \rb_, 1f
    j    fail
1:
    .endm

    .macro TAKEN op, r1, r2, n       # branch must be taken
    li   gp, \n
    \op  \r1, \r2, 1f
    j    fail
1:
    .endm

    .macro NOTTAKEN op, r1, r2, n    # branch must fall through
    li   gp, \n
    \op  \r1, \r2, 1f
    j    2f
1:
    j    fail
2:
    .endm

    .section .text
    .globl _start
_start:
    la   s0, scratch                 # aligned shared word
    la   s1, scratch2                # a different aligned word

    # ---------------- atomics ----------------
    li   t0, 41
    sw   t0, 0(s0)
    lr.w t1, (s0)
    addi t1, t1, 1
    sc.w t2, t1, (s0)
    CHECK t2, 0, 1                   # SC with valid reservation succeeds
    lw   t3, 0(s0)
    CHECK t3, 42, 2                  # and memory holds the new value

    li   t1, 99
    sc.w t2, t1, (s0)                # reservation was consumed
    CHECKNZ t2, 3                    # SC must fail
    lw   t3, 0(s0)
    CHECK t3, 42, 4                  # memory unchanged

    li   t0, 7
    sw   t0, 0(s1)
    lr.w t1, (s0)                    # reserve scratch ...
    li   t4, 55
    sc.w t2, t4, (s1)                # ... but store-conditional elsewhere
    CHECKNZ t2, 5                    # must fail
    lw   t3, 0(s1)
    CHECK t3, 7, 6                   # other word unchanged

    li   t1, 8
    amoadd.w t2, t1, (s0)            # returns old value
    CHECK t2, 42, 7
    lw   t3, 0(s0)
    CHECK t3, 50, 8
    li   t1, 5
    amoswap.w t2, t1, (s0)
    CHECK t2, 50, 9
    lw   t3, 0(s0)
    CHECK t3, 5, 10

    sw   x0, 0(s0)                   # atomic increment loop, 10 times
    li   a4, 10
inc_loop:
retry:
    lr.w t1, (s0)
    addi t1, t1, 1
    sc.w t2, t1, (s0)
    bnez t2, retry                   # backward branch, only if SC failed (never on one hart)
    addi a4, a4, -1
    bnez a4, inc_loop                # backward branch, taken 9 times
    lw   t3, 0(s0)
    CHECK t3, 10, 11

    # ---------------- branches ----------------
    li   a0, -1                      # 0xFFFFFFFF
    li   a1, 1
    TAKEN    blt,  a0, a1, 20        # signed: -1 < 1
    NOTTAKEN bltu, a0, a1, 21        # unsigned: 0xFFFFFFFF > 1
    TAKEN    bge,  a1, a0, 22        # signed: 1 >= -1
    NOTTAKEN bgeu, a1, a0, 23        # unsigned: 1 < 0xFFFFFFFF
    TAKEN    beq,  a0, a0, 24
    NOTTAKEN beq,  a0, a1, 25
    TAKEN    bne,  a0, a1, 26
    NOTTAKEN bne,  a0, a0, 27

    # ---------------- jumps ----------------
    jal  s2, jal_tgt                 # s2 = address of the next instruction
link_here:
    j    after_jal
jal_tgt:
    la   t0, link_here
    CHECKR s2, t0, 30                # link register = pc + 4
    jalr x0, 0(s2)                   # return through a register
after_jal:

    la   t0, jr_base
    jalr t1, 8(t0)                   # target = jr_base + 8
jr_base:
    j    fail                        # +0 must be skipped
    j    fail                        # +4 must be skipped
jr_land:
    la   t2, jr_base
    CHECKR t1, t2, 31                # link = address right after the jalr = jr_base
    la   t3, jr_land
    la   t4, jr_base
    addi t4, t4, 8
    CHECKR t3, t4, 32                # we landed exactly at +8

    # ---------------- range limits ----------------
    li   a5, 0
    beq  x0, x0, far_fwd             # forward branch over ~4000 bytes
    .skip 4000
far_fwd:
    li   a5, 1
    CHECK a5, 1, 40

    li   a5, 0
    j    far_start                   # jal forward over the block below
far_back_target:
    li   a5, 1
    j    far_back_done
    .skip 4000
far_start:
    li   a6, 1
    bne  a6, x0, far_back_target     # backward branch over ~4000 bytes
far_back_done:
    CHECK a5, 1, 41

    li   a5, 0
    j    far_jal_target              # jal forward over ~70 KB (beyond a 16-bit word offset)
    .skip 70000
far_jal_target:
    li   a5, 1
    CHECK a5, 1, 42

    # ---------------- result ----------------
pass:
    la   t5, tohost
    li   t6, 1
    sw   t6, 0(t5)
done_pass:
    j    done_pass

fail:
    slli t5, gp, 1
    ori  t5, t5, 1                   # (test_number << 1) | 1
    la   t4, tohost
    sw   t5, 0(t4)
done_fail:
    j    done_fail

    .section .data
    .align 4
scratch:  .word 0
scratch2: .word 7
    .align 6
tohost:   .dword 0
    .align 6
fromhost: .dword 0
