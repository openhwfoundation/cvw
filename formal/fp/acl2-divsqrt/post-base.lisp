; post-base.lisp
;
; Purpose: Shape of the last lemmas about the RTL: from the raw result, sticky bit and exponent to the register file and flags
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "done")
(value-triple (acl2::tshell-ensure))

; The rounded result, from the raw result sig (at most 8t-1 bits, at the top of a 71-bit word), after t busy cycles
(defund k-out (op s sig stk ue tt md f)
  (let ((e (- (acl2::logext 13 ue) (rtl::bias f))))
    (rtl::kround s (+ (* 2 (ash sig (- (- (+ 72 op) (* 8 tt))))) stk) (+ 1 (* -8 tt) e op) md f 6)))
(defund sig-ok (op sig stk tt fmt)
  (and (<= (expt 2 (+ 69 op)) sig) (= (loghead (- (+ 72 op) (* 8 tt)) sig) 0) (or (= stk 0) (= tt (ncyc fmt)))))
(defund ue-ok (op ue f) ; a root is never subnormal and never overflows
  (let ((e (acl2::logext 13 ue))) (if (= op 1) (and (< 1 e) (< e (* 2 (rtl::bias f)))) (and (< -2200 e) (< e 3200)))))
(defund sign-of (op x y f) (if (= op 1) 0 (logxor (rtl::sgnf x f) (rtl::sgnf y f))))

; Memory stage in cycle C(t+2), Writeback in the next
(defmacro def-post (op fmt tt)
  (let* ((m (1+ tt)) (m1 (1+ m)) (m2 (1+ m1)) (states (names "STATE" (upto m))) (sig (nm "SIG" m1)) (stk (nm "STK" m1)) (ue (nm "UE" m1)))
    `(def-svtv-generalized-thm ,(intern-in-package-of-symbol (concatenate 'string (if (= op 1) "SQRT" "DIV") "-POST-" (fmt-name fmt) (coerce (explode-atom tt 10) 'string)) 'div-run)
       :svtv div-run :unsigned-byte-hyps t
       :input-vars (fs frm rde rdm rdw f3 srca srcb rd1 rd2 readdata)
       :input-var-bindings ((instr (instr-ds ,op ,fmt rs2 rs1 rm rd)))
       :override-vars (,@states ,sig ,stk ,ue)
       :output-vars (,(nm "FLAGS" m1) ,(nm "WE" m1) ,(nm "FLAGS" m2) ,(nm "WE" m2) ,(nm "WD" m2))
       :hyp (and (instr-ok ,fmt rs2 rs1 rm rd fs frm) ,@(ones (names "STATE" (upto tt))) (equal ,(nm "STATE" m) 2)
                 (let ((f (fmtf ,fmt))) (and (not (nodigits ,op (rtl::unbox rd1 f) (rtl::unbox rd2 f) f)) (sig-ok ,op ,sig ,stk ,tt ,fmt) (ue-ok ,op ,ue f))))
       :concl (let* ((f (fmtf ,fmt)) (x (rtl::unbox rd1 f)) (y (rtl::unbox rd2 f)))
                (mv-let (r fl) (k-out ,op (sign-of ,op x y f) ,sig ,stk ,ue ,tt (rtl::eff-rm rm frm) f)
                  (and (equal ,(nm "FLAGS" m1) fl) (equal ,(nm "WE" m1) 0) (equal ,(nm "FLAGS" m2) 0) (equal ,(nm "WE" m2) 1) (equal ,(nm "WD" m2) (rtl::box r f))))))))

; Special operands: done at once
(defmacro def-spec (op fmt)
  `(def-svtv-generalized-thm ,(intern-in-package-of-symbol (concatenate 'string (if (= op 1) "SQRT" "DIV") "-SPECIAL-" (fmt-name fmt)) 'div-run)
     :svtv div-run :unsigned-byte-hyps t
     :input-vars (fs frm rde rdm rdw f3 srca srcb rd1 rd2 readdata)
     :input-var-bindings ((instr (instr-ds ,op ,fmt rs2 rs1 rm rd)))
     :override-vars (state1)
     :output-vars (busy1 we1 flags1 flags2 we2 flags3 we3 wd3)
     :hyp (and (instr-ok ,fmt rs2 rs1 rm rd fs frm) (equal state1 2)
               (let ((f (fmtf ,fmt))) (nodigits ,op (rtl::unbox rd1 f) (rtl::unbox rd2 f) f)))
     :concl (let* ((f (fmtf ,fmt)) (x (rtl::unbox rd1 f)) (y (rtl::unbox rd2 f)))
              (mv-let (r fl) (special-out ,op x y f)
                (and (equal busy1 0) (equal we1 0) (equal flags1 0) (equal flags2 fl) (equal we2 0) (equal flags3 0) (equal we3 1) (equal wd3 (rtl::box r f)))))))
; rv-div and rv-sqrt without their last case
(defund special-out (op x y f)
  (if (= op 1)
      (cond ((rtl::snanp x f) (mv (rtl::qnan f) 16)) ((rtl::nanp x f) (mv (rtl::qnan f) 0)) ((rtl::zerp x f) (mv (rtl::zencode (rtl::sgnf x f) f) 0))
            ((= (rtl::sgnf x f) 1) (mv (rtl::qnan f) 16)) (t (mv (rtl::iencode 0 f) 0)))
    (let ((s (logxor (rtl::sgnf x f) (rtl::sgnf y f))))
      (cond ((or (rtl::snanp x f) (rtl::snanp y f)) (mv (rtl::qnan f) 16)) ((or (rtl::nanp x f) (rtl::nanp y f)) (mv (rtl::qnan f) 0))
            ((or (and (rtl::infp x f) (rtl::infp y f)) (and (rtl::zerp x f) (rtl::zerp y f))) (mv (rtl::qnan f) 16))
            ((rtl::infp x f) (mv (rtl::iencode s f) 0)) ((rtl::zerp y f) (mv (rtl::iencode s f) 8)) (t (mv (rtl::zencode s f) 0))))))
