; steps.lisp
;
; Purpose: Each busy cycle of a run leads to the next one, or ends the digits
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "run-base")

(defun los4 (l) (declare (xargs :mode :program)) (if (atom l) nil (cons (list 'lo (car l)) (los4 (cdr l)))))
(defconst *open* '((:type-prescription ncyc) (:e binary-+) (:e unary--) (:e binary-*) (:e expt) (:e =) (:e equal) (:e not) (:e bitp) (:e natp) (:e posp) (:e integerp) (:e <) (:e unsigned-byte-p) (:e zp)))
(defun op-name (op s k) (declare (xargs :mode :program)) (intern-in-package-of-symbol (concatenate 'string (if (= op 1) "SQRT" "DIV") s (coerce (explode-atom k 10) 'string)) 'div-run))
(defun cyc-in-term (op k) (declare (xargs :mode :program))
  (let ((j (* 4 (1- k)))) `(cyc-in ,op fmt ,k ,j ,@(regs-of j) (xinit ,op (the-x) (the-f)) (sg "D" ,k) (sg "STEP" ,k))))
(defun cyc-out-args (op k) (declare (xargs :mode :program))
  (let ((j (* 4 (1- k))))
    `(,op ,j ,@(regs-of j) (sg "D" ,k) (sg "UE" ,k) (sg "STEP" ,k) (lo (sg "DIG" ,j)) (lo (sg "DIG" ,(+ 1 j))) (lo (sg "DIG" ,(+ 2 j))) (lo (sg "DIG" ,(+ 3 j)))
      ,@(los4 (regs-of (+ 1 j))) ,@(los4 (regs-of (+ 2 j))) ,@(los4 (regs-of (+ 3 j))) ,@(regs-of (+ 4 j))
      (sg "STATE" ,(1+ k)) (sg "STEP" ,(1+ k)) (sg "D" ,(1+ k)) (sg "UE" ,(1+ k)) (sg "BUSY" ,k) (sg "WE" ,k) (sg "FLAGS" ,k))))
(defun bind (vars vals) (declare (xargs :mode :program)) (if (atom vars) nil (cons (list (car vars) (car vals)) (bind (cdr vars) (cdr vals)))))
(defconst *cyc-vars* '(op j ws0 wc0 u0 um0 d ue s dig0 dig1 dig2 dig3 ws1 wc1 u1 um1 ws2 wc2 u2 um2 ws3 wc3 u3 um3 ws4 wc4 u4 um4 state1 s1 d1 ue1 busy we flags))
(defmacro def-step (op k)
  (let* ((j (* 4 (1- k))) (args (cyc-out-args op k)) (a (op-name op "-STEP-A-" k)) (binds `((fmt fmt) (k ,k) (x (xinit ,op (the-x) (the-f))) ,@(bind *cyc-vars* args))))
    `(progn
       (local (defthm ,a
         (implies (and (inputs-ok ,op fmt rs2 rs1 rm rd env) ,(cyc-in-term op k) ,@(states-1 (upto k)) (unsigned-byte-p 13 (sg "UE" ,k))) (cyc-out ,@args))
         :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(inputs-ok cyc-out) *open*))
                  :use (,(op-name op "-CYCLE-" k) (:instance cyc-widths (op ,op) (j ,j) (k ,k) (x (xinit ,op (the-x) (the-f))) (d (sg "D" ,k)) (s (sg "STEP" ,k)) ,@(bind '(ws0 wc0 u0 um0) (regs-of j))))))))
       (local (defthm ,(op-name op "-STEP-B-" k)
         (implies (and (fmt-ok fmt) (,(nm "BUSY-IN-" k) ,op fmt env)) (and ,(cyc-in-term op k) ,@(states-1 (upto k)) (unsigned-byte-p 13 (sg "UE" ,k))))
         :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(,(nm "BUSY-IN-" k) cyc-in) *open*))
                  :use ((:instance ue-width (v (+ (expn ,op (the-x) (the-y) (the-f)) (rtl::bias (the-f))))))))))
       (defthm ,(op-name op "-STEP-" k)
         (implies (and (inputs-ok ,op fmt rs2 rs1 rm rd env) (fmt-ok fmt) (,(nm "BUSY-IN-" k) ,op fmt env))
                  (or ,@(if (< k 7) `((,(nm "BUSY-IN-" (1+ k)) ,op fmt env)) nil) (,(nm "ENDED-" k) ,op fmt env)))
         :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(,(nm "BUSY-IN-" k) ,(nm "BUSY-IN-" (1+ (min k 6))) ,(nm "ENDED-" k) quiet out (:e pin)) *open*))
                  :use (,a ,(op-name op "-STEP-B-" k) ,@(if (= k 7) '(n-7) nil) (:instance cyc-next ,@binds))))))))
(local (defthm n-7 (implies (fmt-ok fmt) (not (<= 8 (ncyc fmt)))) :rule-classes nil :hints (("Goal" :in-theory (enable fmt-ok)))))
(def-step 0 1) (def-step 0 2) (def-step 0 3) (def-step 0 4) (def-step 0 5) (def-step 0 6) (def-step 0 7)
(def-step 1 1) (def-step 1 2) (def-step 1 3) (def-step 1 4) (def-step 1 5) (def-step 1 6) (def-step 1 7)
