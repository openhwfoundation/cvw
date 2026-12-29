; examples.lisp
;
; Purpose: Worked examples on the RTL run, which show that the theorems are not empty
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "run")

; Run one instruction on given operands.  The product is what the multiplier would return for its inputs.
(defun fpu-out (instr f3 rd1 rd2 rd3 mulp)
  (sv::svtv-run (sv::fpu-run)
    (list (cons 'sv::instr instr) (cons 'sv::fs 1) (cons 'sv::frm 0) (cons 'sv::rde 0) (cons 'sv::rdm 0) (cons 'sv::rdw 0)
          (cons 'sv::rd1 rd1) (cons 'sv::rd2 rd2) (cons 'sv::rd3 rd3) (cons 'sv::f3 f3) (cons 'sv::srca 0) (cons 'sv::srcb 0)
          (cons 'sv::mulp mulp) (cons 'sv::readdata 0))))
(defun gives (instr f3 rd1 rd2 rd3 wd flags)
  (let* ((o (fpu-out instr f3 rd1 rd2 rd3 0))
         (o (fpu-out instr f3 rd1 rd2 rd3 (* (cdr (assoc 'sv::mulx o)) (cdr (assoc 'sv::muly o))))))
    (and (equal (cdr (assoc 'sv::illegal o)) 0) (equal (cdr (assoc 'sv::we o)) 1)
         (equal (cdr (assoc 'sv::wd o)) wd) (equal (cdr (assoc 'sv::flags o)) flags))))
; 1 + 2^-53 is a tie: to even, then up
(assert-event (gives (instr-r 0 1 2 1 0 3) 0 #x3ff0000000000000 #x3ca0000000000000 0 #x3ff0000000000000 1))
(assert-event (gives (instr-r 0 1 2 1 3 3) 3 #x3ff0000000000000 #x3ca0000000000000 0 #x3ff0000000000001 1))
; 1 - 1 is -0 when rounding down
(assert-event (gives (instr-r 1 0 2 1 2 3) 2 #xffffffff3f800000 #xffffffff3f800000 0 #xffffffff80000000 0))
; the biggest half squared overflows
(assert-event (gives (instr-r 2 2 2 1 0 3) 0 #xffffffffffff7bff #xffffffffffff7bff 0 #xffffffffffff7c00 5))
; half of the smallest single is a tie to 0: underflow and inexact
(assert-event (gives (instr-r4 #b1000011 0 4 2 1 0 3) 0 #xffffffff00000001 #xffffffff3f000000 #xffffffff00000000 #xffffffff00000000 3))
; infinity * 0 + a quiet NaN is invalid
(assert-event (gives (instr-r4 #b1000011 1 4 2 1 0 3) 0 #x7ff0000000000000 0 #x7ff8000000000000 #x7ff8000000000000 16))
; an operand that is not NaN-boxed counts as the canonical NaN
(assert-event (gives (instr-r 0 0 2 1 0 3) 0 #x000000003f800000 #xffffffff3f800000 0 #xffffffff7fc00000 0))
; 3 * 5 - 15 is an exact 0
(assert-event (gives (instr-r4 #b1000111 1 4 2 1 0 3) 0 #x4008000000000000 #x4014000000000000 #x402e000000000000 0 0))
