; add.lisp
;
; Purpose: Add and subtract, all formats: the whole FPU against the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "join")
(start-sat)
; Each theorem covers fadd (op = 0) and fsub (op = 1).
(add-core fadd-h-core 2)
(add-inputs fadd-h-inputs 2)
(add-cover fadd-h-cover (hp) (t))
(add-join fadd-h 2 fadd-h-inputs
  (fadd-h-core) fadd-h-cover)
(add-core fadd-s-core-special 0 0)
(add-core fadd-s-core-sub-any-to-m1 0 (t nil -1))
(add-core fadd-s-core-sub-0-to-any 0 (t 0 nil))
(add-core fadd-s-core-add-any-to-m1 0 (nil nil -1))
(add-core fadd-s-core-add-0-to-any 0 (nil 0 nil))
(add-inputs fadd-s-inputs 0)
(add-cover fadd-s-cover (sp) (0 (t nil -1) (t 0 nil) (nil nil -1) (nil 0 nil)))
(add-join fadd-s 0 fadd-s-inputs
  (fadd-s-core-special fadd-s-core-sub-any-to-m1 fadd-s-core-sub-0-to-any fadd-s-core-add-any-to-m1 fadd-s-core-add-0-to-any) fadd-s-cover)
(add-core fadd-d-core-special 1 0)
(add-core fadd-d-core-sub-any-to-m30 1 (t nil -30))
(add-core fadd-d-core-sub-m29-to-m2 1 (t -29 -2))
(add-core fadd-d-core-sub-m1-to-1 1 (t -1 1))
(add-core fadd-d-core-sub-2-to-29 1 (t 2 29))
(add-core fadd-d-core-sub-30-to-any 1 (t 30 nil))
(add-core fadd-d-core-add-any-to-m30 1 (nil nil -30))
(add-core fadd-d-core-add-m29-to-m2 1 (nil -29 -2))
(add-core fadd-d-core-add-m1-to-1 1 (nil -1 1))
(add-core fadd-d-core-add-2-to-29 1 (nil 2 29))
(add-core fadd-d-core-add-30-to-any 1 (nil 30 nil))
(add-inputs fadd-d-inputs 1)
(add-cover fadd-d-cover (dp) (0 (t nil -30) (t -29 -2) (t -1 1) (t 2 29) (t 30 nil) (nil nil -30) (nil -29 -2) (nil -1 1) (nil 2 29) (nil 30 nil)))
(add-join fadd-d 1 fadd-d-inputs
  (fadd-d-core-special fadd-d-core-sub-any-to-m30 fadd-d-core-sub-m29-to-m2 fadd-d-core-sub-m1-to-1 fadd-d-core-sub-2-to-29 fadd-d-core-sub-30-to-any fadd-d-core-add-any-to-m30 fadd-d-core-add-m29-to-m2 fadd-d-core-add-m1-to-1 fadd-d-core-add-2-to-29 fadd-d-core-add-30-to-any) fadd-d-cover)
