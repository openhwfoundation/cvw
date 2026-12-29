; easy.lisp
;
; Purpose: fclass, fsgnj and illegal rounding modes: the whole FPU against the specification, for all inputs
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)

(defmacro class-thm (name fmt)
  `(def-fpu-thm ,name :rm 1 :instr (instr-r #b11100 ,fmt 0 rs1 1 rd)
     :concl (let ((f (fmtf ,fmt)))
              (and (equal illegal 0) (equal fwriteint 1) (equal we 0) (equal flags 0)
                   (equal intres (rv-class (unbox rd1 f) f))))))
(class-thm fclass-h 2)
(class-thm fclass-s 0)
(class-thm fclass-d 1)
(defmacro sgnj-thm (name fmt op)
  `(def-fpu-thm ,name :rm ,op :instr (instr-r #b00100 ,fmt rs2 rs1 ,op rd)
     :concl (let ((f (fmtf ,fmt)))
              (and (equal illegal 0) (equal fwriteint 0) (equal we 1) (equal flags 0)
                   (equal wd (box (rv-sgnj (unbox rd1 f) (unbox rd2 f) ,op f) f))))))
(sgnj-thm fsgnj-h 2 0) (sgnj-thm fsgnjn-h 2 1) (sgnj-thm fsgnjx-h 2 2)
(sgnj-thm fsgnj-s 0 0) (sgnj-thm fsgnjn-s 0 1) (sgnj-thm fsgnjx-s 0 2)
(sgnj-thm fsgnj-d 1 0) (sgnj-thm fsgnjn-d 1 1) (sgnj-thm fsgnjx-d 1 2)

; The other theorems ask for a legal rounding mode.  With any other, every instruction that rounds is illegal.
(defund rounds (op5) (member op5 '(#b00000 #b00001 #b00010 #b00011 #b01011 #b01000 #b11000 #b11010)))
(def-fpu-thm bad-rm :hyp (and (< 4 (eff-rm rm frm)) (unsigned-byte-p 5 op5) (rounds op5) (unsigned-byte-p 2 fmt))
  :instr (instr-r op5 fmt rs2 rs1 rm rd) :concl (equal illegal 1))
(def-fpu-thm bad-rm-fma :hyp (and (< 4 (eff-rm rm frm)) (unsigned-byte-p 1 neg-p) (unsigned-byte-p 1 neg-z) (unsigned-byte-p 2 fmt))
  :instr (instr-r4 (fma-opc neg-p neg-z) fmt rs3 rs2 rs1 rm rd) :concl (equal illegal 1))
