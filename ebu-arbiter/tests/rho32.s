    # rho32.s -- rho = lambda * s control test (base ISA, no M extension)
    # Assemble with --defsym WORKER=<0..5> to pick which lambda this worker uses.
    #   worker: 0   1   2   3   4   5
    #   lambda: 4   3   6   2   5   0
    #   rho*1000 (s=200): 800 600 1200 400 1000 0
    #   path:   1   1   2   1   2   1     (2 = overload, bge taken on rho >= 1000)
    # rho is built by repeated addition, so rho_out == lambda * s only if the
    # backward branch ran exactly lambda times.
    .section .text
    .globl _start
_start:
    li    t0, WORKER
    slli  t0, t0, 2
    la    t1, lambda_tbl
    add   t1, t1, t0
    lw    a0, 0(t1)             # lambda_i
    la    t2, svc_time
    lw    a1, 0(t2)             # s
    li    a2, 0                 # rho*1000 accumulator
    beqz  a0, mul_done          # forward branch if lambda == 0
mul_loop:
    add   a2, a2, a1
    addi  a0, a0, -1
    bnez  a0, mul_loop          # backward branch, runs lambda times
mul_done:
    li    a3, 1000
    bge   a2, a3, overload      # forward branch if rho >= 1
stable:
    li    a4, 1
    j     finish
overload:
    li    a4, 2
finish:
    la    t3, rho_out
    sw    a2, 0(t3)
    la    t4, path_out
    sw    a4, 0(t4)
    la    t5, tohost
    li    t6, 1
    sw    t6, 0(t5)             # ends the Wally run; tohost == 1
done:
    j     done

    .section .data
    .align 4
lambda_tbl: .word 4, 3, 6, 2, 5, 0
svc_time:   .word 200
rho_out:    .word 0
path_out:   .word 0
    .align 6
tohost:     .dword 0
    .align 6
fromhost:   .dword 0
