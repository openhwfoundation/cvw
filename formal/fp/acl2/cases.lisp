; cases.lisp
;
; Purpose: Shapes of the add, multiply and fused theorems, and their case splits
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "bitarith")

; Case splits for the bigger formats.  A case is t for no split, 0 for special operands, or (sub lo hi) or (sub lo hi n):
; sub says that the magnitudes subtract, and lo <= d <= hi for a difference d of exponents.  nil is no limit.
; n = 1 asks for normal multiplicands, n = 2 for at least one that is not.
(defund in-case (c fin sub d nrm)
  (cond ((equal c t) t)
        ((atom c) (not fin))
        (t (and fin (iff sub (first c)) (or (null (second c)) (<= (second c) d)) (or (null (third c)) (<= d (third c)))
               (case (fourth c) (1 nrm) (2 (not nrm)) (otherwise t))))))
; Add and subtract: op is 1 for subtract, d the exponent of x less that of y.
(defund add-case (c op rd1 rd2 f)
  (let* ((x (unbox rd1 f)) (y (unbox rd2 f)))
    (in-case c (and (finp x f) (finp y f)) (not (equal (sgnf x f) (logxor op (sgnf y f)))) (- (iex x f) (iex y f)) t)))
; Fused: d is the exponent of the last place of z less that of the product.
(defund fma-case (c neg-p neg-z rd1 rd2 rd3 f)
  (let* ((x (unbox rd1 f)) (y (unbox rd2 f)) (z (unbox rd3 f)))
    (in-case c (and (finp x f) (finp y f) (finp z f)) (not (equal (logxor neg-p (logxor (sgnf x f) (sgnf y f))) (logxor neg-z (sgnf z f))))
             (- (iex z f) (+ (iex x f) (iex y f))) (and (not (equal (expf x f) 0)) (not (equal (expf y f) 0))))))
; The four fused operations differ in two opcode bits: the sign given to the product and to z.
; fmadd 0 0, fmsub 0 1, fnmsub 1 0, fnmadd 1 1
(defund fma-opc (neg-p neg-z) (logior #b1000011 (ash neg-z 2) (ash neg-p 3)))

; The result and flags: r and fl come from the specification or from a model of it.
(defmacro fp-result (f spec)
  `(mv-let (r fl) ,spec
     (and (equal illegal 0) (equal fwriteint 0) (equal we 1) (equal wd (box r ,f)) (equal flags fl))))

; Whatever the multiplier returns, its inputs are the two significands.  x + y is computed as x * 1 + y.
(defmacro mul-inputs (name fmt)
  `(def-fpu-thm ,name :hyp (<= (eff-rm rm frm) 4) :instr (instr-r #b00010 ,fmt rs2 rs1 rm rd)
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f)))
              (implies (and (finp x f) (finp y f)) (and (equal mulx (mul-in x f)) (equal muly (mul-in y f)))))))
(defmacro fma-inputs (name fmt)
  `(def-fpu-thm ,name :hyp (and (<= (eff-rm rm frm) 4) (unsigned-byte-p 1 neg-p) (unsigned-byte-p 1 neg-z))
     :instr (instr-r4 (fma-opc neg-p neg-z) ,fmt rs3 rs2 rs1 rm rd)
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f)))
              (implies (and (finp x f) (finp y f)) (and (equal mulx (mul-in x f)) (equal muly (mul-in y f)))))))
(defmacro add-inputs (name fmt)
  `(def-fpu-thm ,name :hyp (and (<= (eff-rm rm frm) 4) (unsigned-byte-p 1 op)) :instr (instr-r op ,fmt rs2 rs1 rm rd)
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)))
              (implies (finp x f) (and (equal mulx (mul-in x f)) (equal muly (expt 2 52)))))))

; With a product p that fits those inputs, the result is right.
(defmacro mul-core (name fmt)
  `(def-fpu-thm ,name :instr (instr-r #b00010 ,fmt rs2 rs1 rm rd)
     :hyp (and (<= (eff-rm rm frm) 4) (let ((f (fmtf ,fmt))) (prod-ok p (unbox rd1 f) (unbox rd2 f) f)))
     :mulp (let ((f (fmtf ,fmt))) (prod-in p (unbox rd1 f) (unbox rd2 f) f mulp))
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f))) (fp-result f (k-mul x y p (eff-rm rm frm) f)))))
; Collect garbage first: the solver's proofs are big and ACL2 is slow to let them go.
(defmacro fma-core (name fmt &optional (case 't))
  `(progn (value-triple (gc$ :full t)) (def-fpu-thm ,name :instr (instr-r4 (fma-opc neg-p neg-z) ,fmt rs3 rs2 rs1 rm rd)
     :hyp (and (<= (eff-rm rm frm) 4) (unsigned-byte-p 1 neg-p) (unsigned-byte-p 1 neg-z)
               (let ((f (fmtf ,fmt))) (and (prod-ok p (unbox rd1 f) (unbox rd2 f) f) (fma-case ',case neg-p neg-z rd1 rd2 rd3 f))))
     :mulp (let ((f (fmtf ,fmt))) (prod-in p (unbox rd1 f) (unbox rd2 f) f mulp))
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f)) (z (unbox rd3 f))) (fp-result f (k-fma x y z p neg-p neg-z (eff-rm rm frm) f))))))
(defmacro add-core (name fmt &optional (case 't))
  `(def-fpu-thm ,name :instr (instr-r op ,fmt rs2 rs1 rm rd)
     :hyp (and (<= (eff-rm rm frm) 4) (unsigned-byte-p 1 op) (add-case ',case op rd1 rd2 (fmtf ,fmt)))
     :mulp (let ((f (fmtf ,fmt))) (add-in (unbox rd1 f) f mulp))
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f))) (fp-result f (k-add x y op (eff-rm rm frm) f)))))
