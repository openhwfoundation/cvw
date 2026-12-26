; div_unique.smt2: the lemma of div_unique.sv for all integers, as a check by other solvers.  Expected answer: unsat
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
(set-logic QF_NIA)
(declare-const a Int)
(declare-const b Int)
(declare-const q1 Int)
(declare-const r1 Int)
(declare-const q2 Int)
(declare-const r2 Int)
(assert (and (= a (+ (* q1 b) r1)) (<= 0 r1) (< r1 b)))
(assert (and (= a (+ (* q2 b) r2)) (<= 0 r2) (< r2 b)))
(assert (not (and (= q1 q2) (= r1 r2))))
(check-sat)
