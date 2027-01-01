//////////////////////////////////////////////////////////////////////
// WALLY-debug-ex1.S - Putting it All Together 1
//////////////////////////////////////////////////////////////////////
.text
.globl rvtest_entry_point
rvtest_entry_point:
   la   t2, begin_signature

   li   t0, 42

test1:
   sw t0, 0(t2)
   addi t2, t2, 8
1: j 1b

test_end:
   li a0, 0
   j tohost_exit

.data

begin_signature:
   .fill 5*2, 4, 0xdeadbeef
end_signature:

.section .tohost, "aw", @progbits
.align 6
.globl tohost
tohost: .dword 0

.align 6
.globl fromhost
fromhost: .dword 0

# a syscall buffer?
.align 6
magic_mem: .word 0, 0, 0, 0, 0, 0, 0, 0

// Compare the signature with Spike's and report to tohost
#include "../include/selfcheck.h"
