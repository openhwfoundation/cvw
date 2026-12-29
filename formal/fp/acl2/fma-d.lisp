; fma-d.lisp
;
; Purpose: The four fused operations, double: the whole FPU against the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "join")
(include-book "fma-d-a")
(include-book "fma-d-b")
(include-book "fma-d-c")
(include-book "fma-d-d")
(include-book "fma-d-e")
(include-book "fma-d-f")
(include-book "fma-d-g")
(include-book "fma-d-h")
(include-book "fma-d-i")
(start-sat)
(fma-inputs fma-d-inputs 1)
(fma-join fma-d 1 (dp) fma-d-inputs
  (fma-d-core-sub-any-to-m110-n fma-d-core-sub-m109-to-m56-n fma-d-core-sub-m55-to-m1-n fma-d-core-sub-0-to-29-n fma-d-core-sub-30-to-47-n fma-d-core-sub-48-to-50-n fma-d-core-sub-51-to-52-n fma-d-core-sub-53-to-54-n fma-d-core-sub-55-to-56-n fma-d-core-sub-57-to-64-n fma-d-core-sub-65-to-76-n fma-d-core-sub-77-to-92-n fma-d-core-sub-93-to-104-n fma-d-core-sub-105-to-108-n fma-d-core-sub-109-to-any-n fma-d-core-special fma-d-core-add-any-to-m56-n fma-d-core-add-m55-to-m1-n fma-d-core-add-0-to-50-n fma-d-core-add-51-to-56-n fma-d-core-add-57-to-80-n fma-d-core-add-81-to-108-n fma-d-core-add-109-to-any-n fma-d-core-sub-any-to-m110-s fma-d-core-sub-m109-to-m85-s fma-d-core-sub-m84-to-m56-s fma-d-core-sub-m55-to-m30-s fma-d-core-sub-m29-to-m1-s fma-d-core-sub-0-to-29-s fma-d-core-sub-30-to-50-s fma-d-core-sub-51-to-54-s fma-d-core-sub-55-to-60-s fma-d-core-sub-61-to-70-s fma-d-core-sub-71-to-82-s fma-d-core-sub-83-to-95-s fma-d-core-sub-96-to-108-s fma-d-core-sub-109-to-any-s fma-d-core-add-any-to-m110-s fma-d-core-add-m109-to-m56-s fma-d-core-add-m55-to-m1-s fma-d-core-add-0-to-50-s fma-d-core-add-51-to-56-s fma-d-core-add-57-to-80-s fma-d-core-add-81-to-108-s fma-d-core-add-109-to-any-s)
  ((t nil -110 1) (t -109 -56 1) (t -55 -1 1) (t 0 29 1) (t 30 47 1) (t 48 50 1) (t 51 52 1) (t 53 54 1) (t 55 56 1) (t 57 64 1) (t 65 76 1) (t 77 92 1) (t 93 104 1) (t 105 108 1) (t 109 nil 1) 0 (nil nil -56 1) (nil -55 -1 1) (nil 0 50 1) (nil 51 56 1) (nil 57 80 1) (nil 81 108 1) (nil 109 nil 1) (t nil -110 2) (t -109 -85 2) (t -84 -56 2) (t -55 -30 2) (t -29 -1 2) (t 0 29 2) (t 30 50 2) (t 51 54 2) (t 55 60 2) (t 61 70 2) (t 71 82 2) (t 83 95 2) (t 96 108 2) (t 109 nil 2) (nil nil -110 2) (nil -109 -56 2) (nil -55 -1 2) (nil 0 50 2) (nil 51 56 2) (nil 57 80 2) (nil 81 108 2) (nil 109 nil 2)))
