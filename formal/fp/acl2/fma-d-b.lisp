; fma-d-b.lisp
;
; Purpose: Fused operations, double, part b of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-sub-53-to-54-n 1 (t 53 54 1))
(fma-core fma-d-core-sub-55-to-56-n 1 (t 55 56 1))
(fma-core fma-d-core-sub-57-to-64-n 1 (t 57 64 1))
(fma-core fma-d-core-sub-65-to-76-n 1 (t 65 76 1))
(fma-core fma-d-core-sub-77-to-92-n 1 (t 77 92 1))
