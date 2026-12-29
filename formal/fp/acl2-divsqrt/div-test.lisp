; div-test.lisp
;
; Purpose: Run the divide and square root specification on test vectors (testing only, not part of any proof)
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "rvdiv")
(include-book "../acl2/spec-test")
(program)
(defun dt-bad (op mode f vs)
  (if (atom vs) nil
    (mv-let (r fl) (if (equal op "div") (rv-div (nth 0 (car vs)) (nth 1 (car vs)) mode f) (rv-sqrt (nth 0 (car vs)) mode f))
      (if (and (equal r (nth (- (len (car vs)) 2) (car vs))) (equal fl (car (last (car vs)))))
          (dt-bad op mode f (cdr vs))
        (list (car vs) r fl)))))
(defmacro check-ds (name vs)
  `(let* ((ops (str::strtok ,name '(#\_))) (bad (dt-bad (cadr ops) (st-mode (caddr ops)) (st-fmt (car ops)) ,vs)))
     (if bad (cw "~%BAD ~s0 ~x1~%" ,name bad) (cw "~%OK ~s0 ~x1 vectors~%" ,name (len ,vs)))))
