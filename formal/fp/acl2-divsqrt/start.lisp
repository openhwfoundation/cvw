; start.lisp
;
; Purpose: The first cycle in the RTL: special operands finish at once, others load normalized significands, exponent and step count
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "cycle")
(include-book "result")
(include-book "../acl2/product")
(value-triple (acl2::tshell-ensure))

(defund fmtf (fmt) (case fmt (0 (rtl::sp)) (1 (rtl::dp)) (otherwise (rtl::hp))))
; busy cycles: ceiling of (fraction bits + 4) / 8
(defund ncyc (fmt) (case fmt (0 4) (1 7) (otherwise 2)))
; operands that need no digits
(defund nodigits (op x y f)
  (or (rtl::nanp x f) (rtl::infp x f) (rtl::zerp x f)
      (if (= op 1) (= (rtl::sgnf x f) 1) (or (rtl::nanp y f) (rtl::infp y f) (rtl::zerp y f)))))
; exponent of the result before it is normalized; the result is sig * 2^(expn - 70) with sig a 71-bit word
(defund expn (op x y f) (if (= op 1) (ash (+ 70 (rtl::nexp x f)) -1) (- (rtl::nexp x f) (rtl::nexp y f))))
(defund xinit (op x f) (if (= op 1) (ash (rtl::nsig x f) (if (logbitp 0 (rtl::nexp x f)) -1 -2)) (rtl::nsig x f)))

(defmacro def-start (name op fmt)
  `(def-svtv-generalized-thm ,name
     :svtv div-run :unsigned-byte-hyps t
     :input-vars (fs frm rde rdm rdw f3 srca srcb rd1 rd2 readdata)
     :input-var-bindings ((instr (instr-ds ,op ,fmt rs2 rs1 rm rd)))
     :output-vars (state1 step1 ws0 wc0 u0 um0 d1 ue1 busy0 we0 flags0 illegal stalld)
     :hyp (instr-ok ,fmt rs2 rs1 rm rd fs frm)
     :concl (let* ((f (fmtf ,fmt)) (x (rtl::unbox rd1 f)) (y (rtl::unbox rd2 f)))
       (and (equal busy0 1) (equal we0 0) (equal flags0 0) (equal illegal 0) (equal stalld 0)
            (if (nodigits ,op x y f) (equal state1 2)
              (and (equal state1 1) (equal step1 (ncyc ,fmt)) (equal ws0 (xinit ,op x f)) (equal wc0 0) (equal u0 0) (equal um0 (expt 2 70))
                   ,@(if (= op 0) '((equal d1 (rtl::nsig y f))) '((integerp d1) (equal (logtail 71 (lo d1)) 0)))
                   (equal ue1 (loghead 13 (+ (expn ,op x y f) (rtl::bias f))))))))))
(def-start div-start-h 0 2)
(def-start sqrt-start-h 1 2)
(def-start div-start-s 0 0)
(def-start sqrt-start-s 1 0)
(def-start div-start-d 0 1)
(def-start sqrt-start-d 1 1)
