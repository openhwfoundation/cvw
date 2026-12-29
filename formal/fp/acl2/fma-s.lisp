; fma-s.lisp
;
; Purpose: The four fused operations, single: the whole FPU against the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "join")
(start-sat)
(fma-core fma-s-core-special 0 0)
(fma-core fma-s-core-sub-any-to-m26 0 (t nil -26))
(fma-core fma-s-core-sub-m25-to-m1 0 (t -25 -1))
(fma-core fma-s-core-sub-0-to-15 0 (t 0 15))
(fma-core fma-s-core-sub-16-to-21 0 (t 16 21))
(fma-core fma-s-core-sub-22-to-26 0 (t 22 26))
(fma-core fma-s-core-sub-27-to-50 0 (t 27 50))
(fma-core fma-s-core-sub-51-to-any 0 (t 51 nil))
(fma-core fma-s-core-add-any-to-m1 0 (nil nil -1))
(fma-core fma-s-core-add-0-to-26 0 (nil 0 26))
(fma-core fma-s-core-add-27-to-any 0 (nil 27 nil))
(fma-inputs fma-s-inputs 0)
(fma-join fma-s 0 (sp) fma-s-inputs
  (fma-s-core-special fma-s-core-sub-any-to-m26 fma-s-core-sub-m25-to-m1 fma-s-core-sub-0-to-15 fma-s-core-sub-16-to-21 fma-s-core-sub-22-to-26 fma-s-core-sub-27-to-50 fma-s-core-sub-51-to-any fma-s-core-add-any-to-m1 fma-s-core-add-0-to-26 fma-s-core-add-27-to-any)
  (0 (t nil -26) (t -25 -1) (t 0 15) (t 16 21) (t 22 26) (t 27 50) (t 51 nil) (nil nil -1) (nil 0 26) (nil 27 nil)))
