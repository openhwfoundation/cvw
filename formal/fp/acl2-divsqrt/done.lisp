; done.lisp
;
; Purpose: The last cycle in Execute in the RTL: the divider hands its registers to the Memory stage
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "start")
(value-triple (acl2::tshell-ensure))

; What the Memory stage makes of the registers: the result, or one unit less when the residual is negative (74th bit set);
; a square root is doubled.  Bits above the 71 of a doubled word are lost.
(defund mem-sig (op ws wc u um) (loghead 71 (ash (if (logbitp 73 (+ ws wc)) um u) op)))
(defund mem-stk (ws wc) (if (wzero ws wc) 0 1))

(defun fmt-name (fmt) (case fmt (0 "S") (1 "D") (otherwise "H")))
; Cycle Cm is the first in the done state.  All of its results come from the registers after 4(m-1) digits.
(defmacro def-done (op fmt m)
  (let* ((j (* 4 (1- m))) (m1 (1+ m)) (r (regs j)) (ue (nm "UE" m)) (busy (nm "BUSY" m)))
    `(def-svtv-generalized-thm ,(intern-in-package-of-symbol (concatenate 'string (if (= op 1) "SQRT" "DIV") "-DONE-" (fmt-name fmt) (coerce (explode-atom m 10) 'string)) 'div-run)
       :svtv div-run :unsigned-byte-hyps t
       :input-vars (fs frm rde rdm rdw f3 srca srcb rd1 rd2 readdata)
       :input-var-bindings ((instr (instr-ds ,op ,fmt rs2 rs1 rm rd)))
       :override-vars (,@(names "STATE" (upto m)) ,ue ,@r)
       :output-vars (,(nm "SIG" m1) ,(nm "STK" m1) ,(nm "UE" m1) ,busy ,(nm "WE" m) ,(nm "FLAGS" m))
       :hyp (and (instr-ok ,fmt rs2 rs1 rm rd fs frm) (not (nodigits ,op (rtl::unbox rd1 (fmtf ,fmt)) (rtl::unbox rd2 (fmtf ,fmt)) (fmtf ,fmt))) ,@(ones (names "STATE" (upto (1- m)))) (equal ,(nm "STATE" m) 2))
       :concl (and (equal ,(nm "SIG" m1) (mem-sig ,op ,@r)) (equal ,(nm "STK" m1) (mem-stk ,@(take 2 r))) (equal ,(nm "UE" m1) ,ue)
                   (equal ,busy 0) (equal ,(nm "WE" m) 0) (equal ,(nm "FLAGS" m) 0)))))
(def-done 0 2 3)
(def-done 0 0 3) (def-done 0 0 4) (def-done 0 0 5)
(def-done 0 1 3) (def-done 0 1 4) (def-done 0 1 5) (def-done 0 1 6) (def-done 0 1 7) (def-done 0 1 8)
(def-done 1 2 3)
(def-done 1 0 3) (def-done 1 0 4) (def-done 1 0 5)
(def-done 1 1 3) (def-done 1 1 4) (def-done 1 1 5) (def-done 1 1 6) (def-done 1 1 7) (def-done 1 1 8)
