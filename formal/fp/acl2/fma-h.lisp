; fma-h.lisp
;
; Purpose: The four fused operations, half: the whole FPU against the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "join")
(start-sat)
(fma-core fma-h-core 2)
(fma-inputs fma-h-inputs 2)
(fma-join fma-h 2 (hp) fma-h-inputs
  (fma-h-core)
  (t))
