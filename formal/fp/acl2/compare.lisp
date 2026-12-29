; compare.lisp
;
; Purpose: feq, flt, fle, fmin, fmax and their Zfa forms: the whole FPU against the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "run")
(include-book "order")
(start-sat)
(fgl::add-fgl-rewrite rv-feq-is)
(fgl::add-fgl-rewrite rv-flt-is)
(fgl::add-fgl-rewrite rv-minmax-is)
; Compare: the result goes to an integer register.  sel is the rm field.
(defmacro cmp-thm (name fmt sel spec)
  `(def-fpu-thm ,name :rm ,sel :instr (instr-r #b10100 ,fmt rs2 rs1 ,sel rd)
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f)))
              (mv-let (r fl) ,spec
                (and (equal illegal 0) (equal fwriteint 1) (equal we 0) (equal intres r) (equal flags fl))))))
(cmp-thm fle-h 2 0 (rv-flt x y t nil f)) (cmp-thm flt-h 2 1 (rv-flt x y nil nil f)) (cmp-thm feq-h 2 2 (rv-feq x y f))
(cmp-thm fleq-h 2 4 (rv-flt x y t t f)) (cmp-thm fltq-h 2 5 (rv-flt x y nil t f))
(cmp-thm fle-s 0 0 (rv-flt x y t nil f)) (cmp-thm flt-s 0 1 (rv-flt x y nil nil f)) (cmp-thm feq-s 0 2 (rv-feq x y f))
(cmp-thm fleq-s 0 4 (rv-flt x y t t f)) (cmp-thm fltq-s 0 5 (rv-flt x y nil t f))
(cmp-thm fle-d 1 0 (rv-flt x y t nil f)) (cmp-thm flt-d 1 1 (rv-flt x y nil nil f)) (cmp-thm feq-d 1 2 (rv-feq x y f))
(cmp-thm fleq-d 1 4 (rv-flt x y t t f)) (cmp-thm fltq-d 1 5 (rv-flt x y nil t f))
; fmin, fmax and the Zfa forms fminm, fmaxm
(defmacro minmax-thm (name fmt sel max prop)
  `(def-fpu-thm ,name :rm ,sel :instr (instr-r #b00101 ,fmt rs2 rs1 ,sel rd)
     :concl (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f)))
              (mv-let (r fl) (rv-minmax x y ,max ,prop f)
                (and (equal illegal 0) (equal fwriteint 0) (equal we 1) (equal wd (box r f)) (equal flags fl))))))
(minmax-thm fmin-h 2 0 nil nil) (minmax-thm fmax-h 2 1 t nil) (minmax-thm fminm-h 2 2 nil t) (minmax-thm fmaxm-h 2 3 t t)
(minmax-thm fmin-s 0 0 nil nil) (minmax-thm fmax-s 0 1 t nil) (minmax-thm fminm-s 0 2 nil t) (minmax-thm fmaxm-s 0 3 t t)
(minmax-thm fmin-d 1 0 nil nil) (minmax-thm fmax-d 1 1 t nil) (minmax-thm fminm-d 1 2 nil t) (minmax-thm fmaxm-d 1 3 t t)
