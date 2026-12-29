; fma-d-i.lisp
;
; Purpose: Fused operations, double, part i of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-add-51-to-56-s 1 (nil 51 56 2))
(fma-core fma-d-core-add-57-to-80-s 1 (nil 57 80 2))
(fma-core fma-d-core-add-81-to-108-s 1 (nil 81 108 2))
(fma-core fma-d-core-add-109-to-any-s 1 (nil 109 nil 2))
