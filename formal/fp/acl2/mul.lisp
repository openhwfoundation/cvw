; mul.lisp
;
; Purpose: Multiply, all formats: the whole FPU against the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "join")
(start-sat)
(mul-inputs fmul-h-inputs 2) (mul-core fmul-h-core 2) (mul-join fmul-h 2 fmul-h-inputs fmul-h-core)
(mul-inputs fmul-s-inputs 0) (mul-core fmul-s-core 0) (mul-join fmul-s 0 fmul-s-inputs fmul-s-core)
(mul-inputs fmul-d-inputs 1) (mul-core fmul-d-core 1) (mul-join fmul-d 1 fmul-d-inputs fmul-d-core)
