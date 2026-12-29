; convert.lisp
;
; Purpose: Conversions between formats and between integer and float: the whole FPU against the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "bitarith")
(start-sat)
; Format to format.  fmt is the target and sfmt the source.
(defmacro ff-thm (name fmt sfmt)
  `(def-fpu-thm ,name :hyp (<= (eff-rm rm frm) 4) :instr (instr-r #b01000 ,fmt ,sfmt rs1 rm rd)
     :concl (mv-let (r fl) (rv-cvt-ff (unbox rd1 (fmtf ,sfmt)) (rv-mode (eff-rm rm frm)) (fmtf ,sfmt) (fmtf ,fmt))
              (and (equal illegal 0) (equal fwriteint 0) (equal we 1) (equal wd (box r (fmtf ,fmt))) (equal flags fl)))))
(ff-thm fcvt-s-h 0 2) (ff-thm fcvt-d-h 1 2) (ff-thm fcvt-d-s 1 0) (ff-thm fcvt-h-s 2 0) (ff-thm fcvt-h-d 2 1) (ff-thm fcvt-s-d 0 1)

; Integer to float.  ty: 0 w, 1 wu, 2 l, 3 lu.
(defund int-src (ty a) (case ty (0 (acl2::logext 32 a)) (1 (acl2::loghead 32 a)) (2 (acl2::logext 64 a)) (otherwise (acl2::loghead 64 a))))
(defmacro if-thm (name fmt ty)
  `(def-fpu-thm ,name :hyp (<= (eff-rm rm frm) 4) :instr (instr-r #b11010 ,fmt ,ty rs1 rm rd)
     :concl (mv-let (r fl) (rv-cvt-if (int-src ,ty srca) (rv-mode (eff-rm rm frm)) (fmtf ,fmt))
              (and (equal illegal 0) (equal fwriteint 0) (equal we 1) (equal wd (box r (fmtf ,fmt))) (equal flags fl)))))
(if-thm fcvt-h-w 2 0) (if-thm fcvt-h-wu 2 1) (if-thm fcvt-h-l 2 2) (if-thm fcvt-h-lu 2 3)
(if-thm fcvt-s-w 0 0) (if-thm fcvt-s-wu 0 1) (if-thm fcvt-s-l 0 2) (if-thm fcvt-s-lu 0 3)
(if-thm fcvt-d-w 1 0) (if-thm fcvt-d-wu 1 1) (if-thm fcvt-d-l 1 2) (if-thm fcvt-d-lu 1 3)
; Float to integer.  The 32-bit results are sign-extended, wu too.
(defund int-lo (ty) (case ty (0 (- (expt 2 31))) (2 (- (expt 2 63))) (otherwise 0)))
(defund int-hi (ty) (1- (expt 2 (case ty (0 31) (1 32) (2 63) (otherwise 64)))))
(defund int-reg (ty r) (acl2::loghead 64 (if (< ty 2) (acl2::logext 32 r) r)))
(defmacro fi-thm (name fmt ty)
  `(def-fpu-thm ,name :hyp (<= (eff-rm rm frm) 4) :instr (instr-r #b11000 ,fmt ,ty rs1 rm rd)
     :concl (mv-let (r fl) (rv-cvt-fi (unbox rd1 (fmtf ,fmt)) (rv-mode (eff-rm rm frm)) (fmtf ,fmt) (int-lo ,ty) (int-hi ,ty))
              (and (equal illegal 0) (equal fwriteint 1) (equal we 0) (equal fcvtintw 1) (equal cvtint (int-reg ,ty r)) (equal flags fl)))))
(fi-thm fcvt-w-h 2 0) (fi-thm fcvt-wu-h 2 1) (fi-thm fcvt-l-h 2 2) (fi-thm fcvt-lu-h 2 3)
(fi-thm fcvt-w-s 0 0) (fi-thm fcvt-wu-s 0 1) (fi-thm fcvt-l-s 0 2) (fi-thm fcvt-lu-s 0 3)
(fi-thm fcvt-w-d 1 0) (fi-thm fcvt-wu-d 1 1) (fi-thm fcvt-l-d 1 2) (fi-thm fcvt-lu-d 1 3)
