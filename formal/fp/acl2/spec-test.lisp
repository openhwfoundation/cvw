; spec-test.lisp
;
; Purpose: Run the specification on test vectors (testing only, not part of any proof)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "rvfp")
(include-book "std/strings/top" :dir :system)
(program)

(defun st-fmt (s) (cond ((equal s "f16") (hp)) ((equal s "f32") (sp)) (t (dp))))
(defun st-mode (s) (cond ((equal s "rne") 'rne) ((equal s "rz") 'rtz) ((equal s "rd") 'rdn) ((equal s "ru") 'rup) (t 'rna)))
(defun st-width (s) (if (member-equal s '("i32" "ui32")) 32 64))
(defun st-signed (s) (if (member-equal s '("i32" "i64")) t nil))
(defun st-lo (s) (if (st-signed s) (- (expt 2 (1- (st-width s)))) 0))
(defun st-hi (s) (1- (expt 2 (if (st-signed s) (1- (st-width s)) (st-width s)))))

(defun st-spec (ops v)
  (let* ((a (car ops)) (op (cadr ops)) (mode (st-mode (car (last ops)))) (f (st-fmt a)))
    (cond ((equal op "add") (rv-add (nth 0 v) (nth 1 v) 0 mode f))
          ((equal op "sub") (rv-add (nth 0 v) (nth 1 v) 1 mode f))
          ((equal op "mul") (rv-mul (nth 0 v) (nth 1 v) mode f))
          ((equal op "mulAdd") (rv-fma (nth 0 v) (nth 1 v) (nth 2 v) 0 0 mode f))
          ((equal op "eq") (rv-feq (nth 0 v) (nth 1 v) f))
          ((equal op "lt") (rv-flt (nth 0 v) (nth 1 v) nil nil f))
          ((equal op "le") (rv-flt (nth 0 v) (nth 1 v) t nil f))
          ((equal op "to")
           (let ((to (caddr ops)))
             (cond ((member-equal a '("i32" "i64" "ui32" "ui64"))
                    (rv-cvt-if (if (st-signed a) (si (car v) (st-width a)) (car v)) mode (st-fmt to)))
                   ((member-equal to '("i32" "i64" "ui32" "ui64"))
                    (mv-let (r fl) (rv-cvt-fi (car v) mode f (st-lo to) (st-hi to))
                      (mv (mod r (expt 2 (st-width to))) fl)))
                   (t (rv-cvt-ff (car v) mode f (st-fmt to))))))
          (t (mv nil nil)))))

(defun st-bad (ops vs)
  (if (atom vs) nil
    (mv-let (r fl) (st-spec ops (car vs))
      (if (and (equal r (nth (- (len (car vs)) 2) (car vs))) (equal fl (car (last (car vs)))))
          (st-bad ops (cdr vs))
        (list (car vs) r fl)))))

(defmacro check-vectors (name vs)
  `(let ((bad (st-bad (str::strtok ,name '(#\_)) ,vs)))
     (if bad (cw "~%BAD ~s0 ~x1~%" ,name bad) (cw "~%OK ~s0 ~x1 vectors~%" ,name (len ,vs)))))
