; bitarith.lisp
;
; Purpose: Rules that let the bit-level prover use the integer models
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "run")
(include-book "product")

; Keep the rounding mode closed so that the rules below replace the specification by the models.
(fgl::disable-definition rv-mode)
(fgl::add-fgl-rewrite rv-cvt-ff-k)
(fgl::add-fgl-rewrite rv-cvt-if-k)
(fgl::add-fgl-rewrite rv-cvt-fi-k)
(fgl::add-fgl-rewrite rv-add-k)
(fgl::add-fgl-rewrite rv-mul-k)
(fgl::add-fgl-rewrite rv-fma-k)
