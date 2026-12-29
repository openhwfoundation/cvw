; rvdiv.lisp
;
; Purpose: What RISC-V fdiv and fsqrt must return, stated with exact arithmetic
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "../acl2/rvfp")

; Flags as in rvfp.lisp: NV 16, DZ 8, OF 4, UF 2, NX 1.
(defund rv-div (x y mode f)
  (let ((s (logxor (sgnf x f) (sgnf y f))))
    (cond ((or (snanp x f) (snanp y f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f)) (mv (qnan f) 0))
          ((or (and (infp x f) (infp y f)) (and (zerp x f) (zerp y f))) (mv (qnan f) 16))
          ((infp x f) (mv (iencode s f) 0))
          ((zerp y f) (mv (iencode s f) 8))
          ((or (infp y f) (zerp x f)) (mv (zencode s f) 0))
          (t (rv-round (/ (decode x f) (decode y f)) mode f)))))

; The square root may be irrational.  (qsqrt u n) of Russinoff's library is the root if that has fewer than n bits, and
; otherwise a number between the same n-bit neighbours as the root.  Any n of at least prec + 2 rounds the same.
(defund rv-sqrt (x mode f)
  (cond ((snanp x f) (mv (qnan f) 16))
        ((nanp x f) (mv (qnan f) 0))
        ((zerp x f) (mv (zencode (sgnf x f) f) 0))
        ((= (sgnf x f) 1) (mv (qnan f) 16))
        ((infp x f) (mv (iencode 0 f) 0))
        (t (rv-round (qsqrt (decode x f) (* 2 (prec f))) mode f))))
