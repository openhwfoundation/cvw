//////////////////////////////////////////////////////////////////////
// WALLY-debug-csr-read-sweep
//
// Regression test for abstract-command CSR reads: the debugger
// (WALLY-debug-csr-read-sweep.tcl) reads every CSR that both Wally's debug64
// configuration and Spike implement, and checks cmderr and the value.
//
// Program: gives each writable CSR that both implement the same way a
// distinct value, so a read through the wrong path returns the wrong
// value instead of a coincidental 0, then parks. It first freezes the
// counters (mcountinhibit) and sets mcycle and minstret, so they read
// the same on Wally and Spike; it also replaces the PMP setup of
// Spike's boot code with its own. The debugger ends the test by
// resuming at test_end.
//////////////////////////////////////////////////////////////////////

.text
.globl rvtest_entry_point
rvtest_entry_point:
   li   t0, -1                # freeze the counters
   csrw mcountinhibit, t0
                              # mcycle and minstret hold these while frozen
   li   t0, 0x1234567812340b00
   csrw mcycle, t0
   li   t0, 0x1234567812340b02
   csrw minstret, t0
   li   t0, 0x6000            # mstatus.FS = dirty: fcsr usable
   csrs mstatus, t0
   la   t0, mtvec_target
   csrw mtvec, t0
   la   t0, stvec_target
   csrw stvec, t0
   li   t0, 0xa5a503405a3400a4
   csrw mscratch, t0
   li   t0, 0xa5a501405a1400a4
   csrw sscratch, t0
   li   t0, 0xa5a503415a3410a4
   csrw mepc, t0
   li   t0, 0xa5a501415a1410a4
   csrw sepc, t0
   li   t0, 0xa5a503435a3430a4
   csrw mtval, t0
   li   t0, 0xa5a501435a1430a4
   csrw stval, t0
   li   t0, 0xd
   csrw mcause, t0
   li   t0, 0xf
   csrw scause, t0
   li   t0, 0xb109
   csrw medeleg, t0
   li   t0, 0x222
   csrw mideleg, t0
   li   t0, 0xaaa
   csrw mie, t0
   li   t0, 0x5
   csrw mcounteren, t0
   li   t0, 0x2
   csrw scounteren, t0
   li   t0, 0x45
   csrw fcsr, t0
   li   t0, 0x125a5a5a5a5400
   csrw pmpaddr0, t0
   li   t0, 0xc3c3c3c3c3c00
   csrw pmpaddr15, t0
   li   t0, 0xf
   csrw pmpcfg0, t0
park:
   j    park

test_end:
   la   t2, begin_signature
   li   t0, 0x600dc0de        # reached test_end
   sw   t0, 0(t2)
   sw   t0, 4(t2)
   li   a0, 0
   j    tohost_exit

// mtvec and stvec point here; no trap is taken
.balign 64
mtvec_target:
   j    mtvec_target
.balign 64
stvec_target:
   j    stvec_target

.data
begin_signature:
   .fill 2, 4, 0xdeadbeef
end_signature:
   .dword 0

.section .tohost, "aw", @progbits
.align 6
.globl tohost
tohost: .dword 0
.align 6
.globl fromhost
fromhost: .dword 0

// Compare the signature with Spike's and report to tohost
#include "../include/selfcheck.h"
