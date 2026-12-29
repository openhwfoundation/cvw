; fma-d-c.lisp
;
; Purpose: Fused operations, double, part c of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-sub-93-to-104-n 1 (t 93 104 1))
(fma-core fma-d-core-sub-105-to-108-n 1 (t 105 108 1))
(fma-core fma-d-core-sub-109-to-any-n 1 (t 109 nil 1))
(fma-core fma-d-core-special 1 0)
(fma-core fma-d-core-add-any-to-m56-n 1 (nil nil -56 1))
(fma-core fma-d-core-add-m55-to-m1-n 1 (nil -55 -1 1))
