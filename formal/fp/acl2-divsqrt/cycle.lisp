; cycle.lisp
;
; Purpose: Each cycle of the divider in the RTL: four stages, the step counter and early termination
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "rtl-div")
(include-book "stage-is")
(value-triple (acl2::tshell-ensure))

; An output that could be X, as the bit-level prover sees it, is an integer when its two halves agree.  lo takes one half.
(fgl::def-fgl-rewrite integerp-of-4vec-fgl (equal (integerp (4vec u l)) (equal (ifix u) (ifix l))) :hints (("Goal" :in-theory (enable 4vec))))
(defund lo (x) (4vec->lower x))
(defthmd lo-of-integer (implies (integerp x) (equal (lo x) x)) :hints (("Goal" :in-theory (enable lo 4vec->lower))))
(fgl::disable-definition lo)
(fgl::def-fgl-rewrite lo-of-integer-fgl (implies (and (syntaxp (not (fgl::fgl-object-case x :g-apply))) (integerp x)) (equal (lo x) x)) :hints (("Goal" :in-theory (enable lo-of-integer))))
(fgl::def-fgl-rewrite lo-of-4vec-fgl (equal (lo (4vec u l)) (ifix l)) :hints (("Goal" :in-theory (enable lo))))

; R-type floating-point instruction.  fmt: 0 single, 1 double, 2 half.
(defund instr-r (op5 fmt rs2 rs1 rm rd)
  (logior #x53 (ash rd 7) (ash rm 12) (ash rs1 15) (ash rs2 20) (ash fmt 25) (ash op5 27)))
; fdiv or fsqrt
(defund instr-ds (op fmt rs2 rs1 rm rd) (if (= op 1) (instr-r 11 fmt 0 rs1 rm rd) (instr-r 3 fmt rs2 rs1 rm rd)))
(defund instr-ok (fmt rs2 rs1 rm rd fs frm)
  (and (unsigned-byte-p 2 fmt) (not (= fmt 3)) (unsigned-byte-p 5 rs2) (unsigned-byte-p 5 rs1) (unsigned-byte-p 5 rd) (unsigned-byte-p 3 rm)
       (unsigned-byte-p 2 fs) (not (= fs 0)) (unsigned-byte-p 3 frm) (<= (if (= rm 7) frm rm) 4)))

; Cycle Cm, m = 1 to 7, in the busy state (1), whatever the registers hold.  State 2 is done.
(defun names (s l) (declare (xargs :mode :program)) (if (atom l) nil (cons (nm s (car l)) (names s (cdr l)))))
(defun upto (n) (declare (xargs :mode :program)) (if (zp n) nil (append (upto (1- n)) (list n))))
(defun los (l) (declare (xargs :mode :program)) (if (atom l) nil (cons (list 'lo (car l)) (los (cdr l)))))
(defun regs (j) (declare (xargs :mode :program)) (list (nm "WS" j) (nm "WC" j) (nm "U" j) (nm "UM" j)))
(defun ones (l) (declare (xargs :mode :program)) (if (atom l) nil (cons (list 'equal (car l) 1) (ones (cdr l)))))
(defun stage-claims (op j n m)
  (declare (xargs :mode :program))
  (if (zp n) nil
    (cons `(stage-is ,op ,j ,@(if (= j (* 4 (1- m))) (regs j) (los (regs j))) ,(nm "D" m) (lo ,(nm "DIG" j)) ,@(los (regs (1+ j))))
          (stage-claims op (1+ j) (1- n) m))))
(defun ints (l) (declare (xargs :mode :program)) (if (atom l) nil (cons (list 'integerp (car l)) (ints (cdr l)))))
(defmacro def-cycle (op m)
  (let* ((j (* 4 (1- m))) (step (nm "STEP" m)) (step1 (nm "STEP" (1+ m))) (d (nm "D" m)) (d1 (nm "D" (1+ m))) (ue (nm "UE" m)) (ue1 (nm "UE" (1+ m)))
         (state1 (nm "STATE" (1+ m))) (states (names "STATE" (upto m))) (busy (nm "BUSY" m)) (we (nm "WE" m)) (flags (nm "FLAGS" m)))
    `(def-svtv-generalized-thm ,(intern-in-package-of-symbol (concatenate 'string (if (= op 1) "SQRT" "DIV") "-CYCLE-" (coerce (explode-atom m 10) 'string)) 'div-run)
       :svtv div-run :unsigned-byte-hyps t
       :input-vars (fs frm rde rdm rdw f3 srca srcb rd1 rd2 readdata)
       :input-var-bindings ((instr (instr-ds ,op fmt rs2 rs1 rm rd)))
       :override-vars (,@states ,step ,d ,ue ,@(regs j))
       :output-vars (,(nm "DIG" j) ,(nm "DIG" (+ 1 j)) ,(nm "DIG" (+ 2 j)) ,(nm "DIG" (+ 3 j)) ,@(regs (+ 1 j)) ,@(regs (+ 2 j)) ,@(regs (+ 3 j)) ,@(regs (+ 4 j))
                     ,state1 ,step1 ,d1 ,ue1 ,busy ,we ,flags)
       :hyp (and (instr-ok fmt rs2 rs1 rm rd fs frm) ,@(ones states) (< ,d (expt 2 71)))
       :concl (and ,@(stage-claims op j 4 m)
                   (equal ,state1 (if (or (equal ,step 1) (wzero ,@(take 2 (regs j)))) 2 1)) (equal ,step1 (loghead 4 (1- ,step))) (equal ,d1 ,d) (equal ,ue1 ,ue)
                   (equal ,busy 1) (equal ,we 0) (equal ,flags 0)
                   (implies (aligned ,op ,j ,@(regs j) ,d) (and ,@(ints (regs (+ 4 j)))))))))
(def-cycle 0 1) (def-cycle 0 2) (def-cycle 0 3) (def-cycle 0 4) (def-cycle 0 5) (def-cycle 0 6) (def-cycle 0 7)
(def-cycle 1 1) (def-cycle 1 2) (def-cycle 1 3) (def-cycle 1 4) (def-cycle 1 5) (def-cycle 1 6) (def-cycle 1 7)
