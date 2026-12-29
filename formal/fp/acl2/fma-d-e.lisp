; fma-d-e.lisp
;
; Purpose: Fused operations, double, part e of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-sub-any-to-m110-s 1 (t nil -110 2))
(fma-core fma-d-core-sub-m109-to-m85-s 1 (t -109 -85 2))
(fma-core fma-d-core-sub-m84-to-m56-s 1 (t -84 -56 2))
(fma-core fma-d-core-sub-m55-to-m30-s 1 (t -55 -30 2))
(fma-core fma-d-core-sub-m29-to-m1-s 1 (t -29 -1 2))
(fma-core fma-d-core-sub-0-to-29-s 1 (t 0 29 2))
