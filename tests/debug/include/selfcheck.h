//////////////////////////////////////////////////////////////////////
// selfcheck.h
//
// Self-checking end of a debug test. Include it at the end of the
// test, after end_signature; it provides tohost_exit, so the test
// must not define its own. The Sdext tests get it through SDEXT_END
// (sdext.h).
//
// tohost_exit: if the test reports a failure itself (a0 != 0), that
// code goes to tohost unchanged. Otherwise every word from
// begin_signature to end_signature is compared with
// selfcheck_expected; a0 becomes the number of the first mismatching
// word, counted from 1, or stays 0 if all match. The result goes to
// tohost as (a0 << 1) | 1, so 1 means pass.
//
// selfcheck_expected is Spike's signature for the same test. The
// Makefile builds the test twice: pass 1 fills the table with zeros
// and runs it on Spike to get the signature; pass 2 includes that
// signature (SELFCHECK_EXPECTED, written by selfcheck_gen.py). The
// table is the same size in both passes and lives in its own section
// at the end of memory, so no other address moves between passes
// (the Makefile checks that every symbol keeps its address).
//////////////////////////////////////////////////////////////////////

.text
.globl tohost_exit
tohost_exit:
   bnez a0, 3f                    // the test already found a failure
   la   t0, begin_signature
   la   t1, end_signature
   la   t2, selfcheck_expected
   li   t3, 0                     // words compared so far
1: bgeu t0, t1, 3f                // all matched: a0 = 0
   addi t3, t3, 1
   lw   t4, 0(t0)
   lw   t5, 0(t2)
   bne  t4, t5, 2f
   addi t0, t0, 4
   addi t2, t2, 4
   j    1b
2: mv   a0, t3                    // first mismatch, counted from 1
3: slli a0, a0, 1
   ori  a0, a0, 1
   la   t0, tohost
   sw   a0, 0(t0)
4: j    4b

.section .selfcheck, "a", @progbits
.align 2
.globl selfcheck_expected
selfcheck_expected:
#ifdef SELFCHECK_EXPECTED
#include SELFCHECK_EXPECTED
#else
   .fill (end_signature - begin_signature) / 4, 4, 0
#endif
