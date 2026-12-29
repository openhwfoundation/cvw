; fma-d-f.lisp
;
; Purpose: Fused operations, double, part f of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-sub-30-to-50-s 1 (t 30 50 2))
(fma-core fma-d-core-sub-51-to-54-s 1 (t 51 54 2))
(fma-core fma-d-core-sub-55-to-60-s 1 (t 55 60 2))
(fma-core fma-d-core-sub-61-to-70-s 1 (t 61 70 2))
