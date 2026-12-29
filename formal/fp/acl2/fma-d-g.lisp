; fma-d-g.lisp
;
; Purpose: Fused operations, double, part g of the case split (joined in fma-d.lisp)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")
(start-sat)
; -n: both multiplicands are normal, -s: at least one is not
(fma-core fma-d-core-sub-71-to-82-s 1 (t 71 82 2))
(fma-core fma-d-core-sub-83-to-95-s 1 (t 83 95 2))
(fma-core fma-d-core-sub-96-to-108-s 1 (t 96 108 2))
(fma-core fma-d-core-sub-109-to-any-s 1 (t 109 nil 2))
