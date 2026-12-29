; run.lisp
;
; Purpose: Instruction encodings and the shape shared by all FPU theorems
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "rtl")
(include-book "sat")
(include-book "rvfp")

; R-type floating-point instruction.  fmt: 0 single, 1 double, 2 half.
(defund instr-r (op5 fmt rs2 rs1 rm rd)
  (logior #x53 (ash rd 7) (ash rm 12) (ash rs1 15) (ash rs2 20) (ash fmt 25) (ash op5 27)))
; Fused multiply-add
(defund instr-r4 (opc fmt rs3 rs2 rs1 rm rd)
  (logior opc (ash rd 7) (ash rm 12) (ash rs1 15) (ash rs2 20) (ash fmt 25) (ash rs3 27)))
(defund fmtf (fmt) (case fmt (0 (sp)) (1 (dp)) (otherwise (hp))))

; Start the helper process that runs the SAT solver.
(defmacro start-sat () '(value-triple (acl2::tshell-ensure)))

; Inputs that may be anything.  FS is not Off.  The dynamic rounding mode need not be legal.
(defund inputs-ok (rs1 rs2 rs3 rd fs frm rd1 rd2 rd3 srca srcb rde rdm rdw readdata mulp)
  (and (unsigned-byte-p 5 rs1) (unsigned-byte-p 5 rs2) (unsigned-byte-p 5 rs3) (unsigned-byte-p 5 rd)
       (unsigned-byte-p 2 fs) (not (equal fs 0)) (unsigned-byte-p 3 frm)
       (unsigned-byte-p 64 rd1) (unsigned-byte-p 64 rd2) (unsigned-byte-p 64 rd3)
       (unsigned-byte-p 64 srca) (unsigned-byte-p 64 srcb)
       (unsigned-byte-p 5 rde) (unsigned-byte-p 5 rdm) (unsigned-byte-p 5 rdw)
       (unsigned-byte-p 64 readdata) (unsigned-byte-p 106 mulp)))

; The outputs of the run, bound to names, around a conclusion.
(defun fpu-claim (instr rm mulp concl)
  (declare (xargs :guard t))
  `(let* ((outs (sv::svtv-run (sv::fpu-run)
                  (list (cons 'sv::instr ,instr) (cons 'sv::fs fs) (cons 'sv::frm frm)
                        (cons 'sv::rde rde) (cons 'sv::rdm rdm) (cons 'sv::rdw rdw)
                        (cons 'sv::rd1 rd1) (cons 'sv::rd2 rd2) (cons 'sv::rd3 rd3)
                        (cons 'sv::f3 ,(or rm 'rm)) (cons 'sv::srca srca) (cons 'sv::srcb srcb)
                        (cons 'sv::mulp ,mulp) (cons 'sv::readdata readdata))))
          (illegal (cdr (assoc 'sv::illegal outs))) (flags (cdr (assoc 'sv::flags outs)))
          (intres (cdr (assoc 'sv::intres outs))) (fwriteint (cdr (assoc 'sv::fwriteint outs)))
          (wd (cdr (assoc 'sv::wd outs))) (we (cdr (assoc 'sv::we outs)))
          (cvtint (cdr (assoc 'sv::cvtint outs))) (fcvtintw (cdr (assoc 'sv::fcvtintw outs)))
          (mulx (cdr (assoc 'sv::mulx outs))) (muly (cdr (assoc 'sv::muly outs))))
     (declare (ignorable illegal flags intres fwriteint wd we cvtint fcvtintw mulx muly))
     ,concl))
(defun fpu-hyps (hyp)
  (declare (xargs :guard t))
  `(and (inputs-ok rs1 rs2 rs3 rd fs frm rd1 rd2 rd3 srca srcb rde rdm rdw readdata mulp) (unsigned-byte-p 3 rm) ,hyp))

; A theorem proved at bit level: name, instruction, its rm field, extra hypotheses, conclusion over the outputs.
; :mulp gives the product returned by the significand multiplier; without it the product may be anything.
(defmacro def-fpu-thm (name &key instr rm (hyp 't) concl (mulp 'mulp))
  `(fgl::def-fgl-thm ,name :hyp ,(fpu-hyps hyp) :concl ,(fpu-claim instr rm mulp concl) :rule-classes nil))
; A theorem of the same shape that follows from others.
(defmacro def-fpu-cor (name &key instr rm (hyp 't) concl hints)
  `(defthm ,name (implies ,(fpu-hyps hyp) ,(fpu-claim instr rm 'mulp concl)) :rule-classes nil :hints ,hints))
