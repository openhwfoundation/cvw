; fma-d-h.lisp
;
; Purpose: Fused operations, double, part h of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-add-any-to-m110-s 1 (nil nil -110 2))
(fma-core fma-d-core-add-m109-to-m56-s 1 (nil -109 -56 2))
(fma-core fma-d-core-add-m55-to-m1-s 1 (nil -55 -1 2))
(fma-core fma-d-core-add-0-to-50-s 1 (nil 0 50 2))
