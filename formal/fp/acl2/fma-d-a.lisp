; fma-d-a.lisp
;
; Purpose: Fused operations, double, part a of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-sub-any-to-m110-n 1 (t nil -110 1))
(fma-core fma-d-core-sub-m109-to-m56-n 1 (t -109 -56 1))
(fma-core fma-d-core-sub-m55-to-m1-n 1 (t -55 -1 1))
(fma-core fma-d-core-sub-0-to-29-n 1 (t 0 29 1))
(fma-core fma-d-core-sub-30-to-47-n 1 (t 30 47 1))
(fma-core fma-d-core-sub-48-to-50-n 1 (t 48 50 1))
(fma-core fma-d-core-sub-51-to-52-n 1 (t 51 52 1))
