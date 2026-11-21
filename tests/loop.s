.option norvc
.section .text
.global _start
_start:
    addi x5, x0, 0
    addi x6, x0, 8
loop:
    addi x5, x5, 1
    bne  x5, x6, loop
    la   x7, tohost
    li   x28, 1
    sw   x28, 0(x7)
done:
    j    done

.section .data
.align 6
.global tohost
tohost: .dword 0
