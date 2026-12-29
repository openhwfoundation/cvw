; examples.lisp
;
; Purpose: Worked examples on the RTL run, which show that the theorems are not empty
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "run-base")

(defun ex-env (op fmt a b rm frm)
  (list (cons 'instr (instr-ds op fmt 2 1 rm 3)) (cons 'fs 1) (cons 'frm frm) (cons 'rde 0) (cons 'rdm 0) (cons 'rdw 0) (cons 'f3 0)
        (cons 'srca 0) (cons 'srcb 0) (cons 'rd1 a) (cons 'rd2 b) (cons 'readdata 0)))
(defun first-idle (k n run) (declare (xargs :measure (nfix n))) (cond ((zp n) nil) ((equal (out 'busy k run) 0) k) (t (first-idle (+ 1 k) (1- n) run))))
; The result, the flags, and the cycle in which the divider lets go; nil if anything was written too early.
(defun ex-out (op fmt a b rm frm)
  (let* ((run (svtv-run (div-run) (ex-env op fmt a b rm frm))) (m (first-idle 0 9 run)))
    (and m (done-at m (out 'wd (+ 2 m) run) (out 'flags (+ 1 m) run) run) (list (out 'wd (+ 2 m) run) (out 'flags (+ 1 m) run) m))))
; The hypotheses of the theorems hold for such an environment.
(assert-event (svtv-override-triplemaplist-envs-match (div-run-triplemaplist) (ex-env 0 1 0 0 0 0) nil))
(assert-event (instr-ok 1 2 1 0 3 1 0))
; Answers found by hand.  The last number is the cycle in which the divider lets go.
(assert-event (equal (ex-out 0 1 #x3ff0000000000000 #x4008000000000000 0 0) '(#x3fd5555555555555 1 8))) ; 1/3
(assert-event (equal (ex-out 0 1 #x4010000000000000 #x4000000000000000 0 0) '(#x4000000000000000 0 3))) ; 4/2 is exact: the digits stop early
(assert-event (equal (ex-out 0 1 #x3ff0000000000000 0 0 0) '(#x7ff0000000000000 8 1))) ; 1/0 is infinity and raises DZ
(assert-event (equal (ex-out 0 1 0 0 0 0) '(#x7ff8000000000000 16 1))) ; 0/0
(assert-event (equal (ex-out 1 1 #x4000000000000000 0 0 0) '(#x3ff6a09e667f3bcd 1 8))) ; the root of 2
(assert-event (equal (ex-out 1 1 #xbff0000000000000 0 0 0) '(#x7ff8000000000000 16 1))) ; the root of -1
(assert-event (equal (ex-out 1 1 #x8000000000000000 0 0 0) '(#x8000000000000000 0 1))) ; the root of -0
(assert-event (equal (ex-out 0 1 1 #x4000000000000000 0 0) '(0 3 3))) ; the smallest number / 2 is a tie to 0: underflow and inexact
(assert-event (equal (ex-out 0 1 #x7fefffffffffffff 1 7 3) '(#x7ff0000000000000 5 8))) ; the largest number / the smallest overflows; the mode comes from frm
(assert-event (equal (ex-out 1 1 1 0 0 0) '(#x1e60000000000000 0 3))) ; the root of 2^-1074 is 2^-537 exactly
(assert-event (equal (ex-out 0 0 #xffffffff3f800000 #xffffffff40400000 0 0) '(#xffffffff3eaaaaab 1 5))) ; 1/3 in single
(assert-event (equal (ex-out 0 2 #xffffffffffff3c00 #xffffffffffff4200 0 0) '(#xffffffffffff3555 1 3))) ; 1/3 in half
(assert-event (equal (ex-out 1 2 #xffffffffffff4000 0 0 0) '(#xffffffffffff3da8 1 3))) ; the root of 2 in half
(assert-event (equal (ex-out 1 0 #xffffffff41100000 0 0 0) '(#xffffffff40400000 0 3))) ; the root of 9 in single
(assert-event (equal (ex-out 0 0 #x3f800000 #xffffffff3f800000 0 0) '(#xffffffff7fc00000 0 1))) ; an operand that is not NaN-boxed counts as NaN
(assert-event (equal (ex-out 0 1 #x3ff0010000000000 #x3ff0000000000000 0 0) '(#x3ff0010000000000 0 4))) ; (1 + 2^-8) / 1 needs one more cycle
