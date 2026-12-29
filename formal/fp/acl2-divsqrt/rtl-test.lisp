; rtl-test.lisp
;
; Purpose: Run the RTL on test vectors (testing only, not part of any proof)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "examples")
(program)
; A vector is (mode x y result flags); a square root has no y.
(defun rt-box (fmt a) (case fmt (1 a) (0 (logior #xffffffff00000000 a)) (otherwise (logior #xffffffffffff0000 a))))
(defun rt-bad (op fmt mode vs)
  (if (atom vs) nil
    (let* ((v (car vs)) (n (len v)) (r (ex-out op fmt (rt-box fmt (nth 0 v)) (rt-box fmt (if (= op 1) 0 (nth 1 v))) mode 0)))
      (if (and (equal (car r) (rt-box fmt (nth (- n 2) v))) (equal (cadr r) (nth (- n 1) v))) (rt-bad op fmt mode (cdr vs)) (list v r)))))
(defmacro check-rtl (name vs)
  `(let* ((ops (str::strtok ,name '(#\_)))
          (bad (rt-bad (if (equal (cadr ops) "sqrt") 1 0) (cond ((equal (car ops) "f16") 2) ((equal (car ops) "f32") 0) (t 1))
                       (cond ((equal (caddr ops) "rne") 0) ((equal (caddr ops) "rz") 1) ((equal (caddr ops) "rd") 2) ((equal (caddr ops) "ru") 3) (t 4)) ,vs)))
     (if bad (cw "~%BAD ~s0 ~x1~%" ,name bad) (cw "~%OK ~s0 ~x1 vectors~%" ,name (len ,vs)))))
