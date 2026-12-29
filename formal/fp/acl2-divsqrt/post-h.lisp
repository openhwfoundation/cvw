; post-h.lisp
;
; Purpose: Rounding and flags in the RTL: half precision, and the special operands of every format
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "post-base")
(value-triple (acl2::tshell-ensure))
(def-post 0 2 2)
(def-post 1 2 2)
(def-spec 0 2) (def-spec 1 2) (def-spec 0 0) (def-spec 1 0) (def-spec 0 1) (def-spec 1 1)
