; stage.lisp
;
; Purpose: One radix-4 stage of the divider as an integer function of its registers, and the invariant it keeps
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "srt")
(include-book "../acl2/sat")
(value-triple (acl2::tshell-ensure))

; The table for a column that is not a constant
(fgl::def-fgl-rewrite limit-fgl
  (implies (and (integerp a) (<= 0 a) (< a 8) (syntaxp (integerp i)))
           (equal (limit i a)
             (cond ((equal a 0) (limit i 0)) ((equal a 1) (limit i 1)) ((equal a 2) (limit i 2)) ((equal a 3) (limit i 3))
                   ((equal a 4) (limit i 4)) ((equal a 5) (limit i 5)) ((equal a 6) (limit i 6)) (t (limit i 7)))))
  :hints (("Goal" :in-theory (enable limit) :cases ((= a 0) (= a 1) (= a 2) (= a 3) (= a 4) (= a 5) (= a 6) (= a 7)))))
(fgl::disable-definition limit)

; The registers: residual ws + wc in carry-save form (74 bits, 4 before the point), result u and result minus one unit um
; (71 bits, 1 before the point), divisor d.  u is the quotient modulo 2.
(defund est (ws wc) (acl2::logext 7 (ash (acl2::loghead 8 (+ (ash ws -66) (ash wc -66))) -1)))
(defund col (op u d) (if (= op 1) (if (logbitp 70 u) 7 (acl2::loghead 3 (ash u -66))) (acl2::loghead 3 (ash d -67))))
(defund times (q x) (case q (2 (* 2 x)) (1 x) (0 0) (-1 (- x)) (otherwise (- (* 2 x)))))
(defund sq (q x) (case q ((2 -2) (* 4 x)) ((1 -1) x) (otherwise 0)))
; what the carry-save adder adds to the residual
(defund addend (op q k u d)
  (if (= op 1) (acl2::loghead 74 (- (+ (* 2 (times q u)) (sq q k))))
    (acl2::loghead 74 (if (< 0 q) (lognot (times q d)) (- (times q d))))))
(defund carry-in (op q) (if (and (= op 0) (< 0 q)) 1 0))
(defund csa-s (a b c) (acl2::loghead 74 (ash (logxor a b c) 2)))
(defund csa-c (a b c cin) (acl2::loghead 74 (ash (+ cin (* 2 (logior (logand a b) (logand a c) (logand b c)))) 2)))
(defund stage (op j ws wc u d) ; digit and next ws wc u um
  (let* ((k (kk j)) (q (sel op j (col op u d) (est ws wc))) (a (addend op q k u d)) (u1 (acl2::loghead 71 (+ u (times q k)))))
    (mv q (csa-s ws wc a) (csa-c ws wc a (carry-in op q)) u1 (acl2::loghead 71 (- u1 k)))))

(defund wval (ws wc) (acl2::logext 74 (+ ws wc)))
(defund uval (j u) (if (and (not (= j 0)) (= u 0)) (* 2 (one)) u))
(defund regs-ok (op j ws wc u um x d)
  (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (unsigned-byte-p 71 u)
       (if (= j 0) (and (= wc 0) (= um (one))) (= um (acl2::loghead 71 (- u (* 4 (kk j))))))
       (if (= op 1) (root-inv j (wval ws wc) (uval j u) x) (div-inv j (wval ws wc) (uval j u) x d))))
(defund opnds-ok (op x d)
  (and (integerp x) (integerp d)
       (if (= op 1) (and (<= (/ (one) 4) x) (< x (one))) (and (<= (one) x) (< x (* 2 (one))) (<= (one) d) (< d (* 2 (one)))))))

; Facts about 74-bit words, proved by SAT
(fgl::def-fgl-thm csa-sum
  :hyp (and (unsigned-byte-p 74 a) (unsigned-byte-p 74 b) (unsigned-byte-p 74 c) (unsigned-byte-p 1 cin))
  :concl (equal (wval (csa-s a b c) (csa-c a b c cin)) (acl2::logext 74 (* 4 (+ a b c cin))))
  :rule-classes nil)
(fgl::def-fgl-thm est-is
  :hyp (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (<= (* -6 (one)) (wval ws wc)))
  :concl (est-ok (est ws wc) (wval ws wc))
  :rule-classes nil)

; With q concrete and the residual small, the wrapped sum is the exact one.
(fgl::def-fgl-thm addend-div
  :hyp (and (unsigned-byte-p 71 d) (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (signed-byte-p 3 q) (<= -2 q) (<= q 2))
  :concl (equal (acl2::logext 74 (* 4 (+ ws wc (addend 0 q k u d) (carry-in 0 q)))) (acl2::logext 74 (* 4 (- (wval ws wc) (times q d)))))
  :rule-classes nil)
(fgl::def-fgl-thm addend-root
  :hyp (and (unsigned-byte-p 71 u) (unsigned-byte-p 71 k) (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (signed-byte-p 3 q) (<= -2 q) (<= q 2))
  :concl (equal (acl2::logext 74 (* 4 (+ ws wc (addend 1 q k u d) (carry-in 1 q)))) (acl2::logext 74 (* 4 (- (wval ws wc) (+ (* 2 (times q u)) (sq q k))))))
  :rule-classes nil)
(fgl::def-fgl-thm col-div
  :hyp (and (unsigned-byte-p 71 d) (<= (one) d))
  :concl (dbits-ok (col 0 u d) d)
  :rule-classes nil)
(fgl::def-fgl-thm col-root
  :hyp (and (unsigned-byte-p 71 u) (<= (/ (one) 2) u) (<= u (one)))
  :concl (qbits-ok (col 1 u d) u)
  :rule-classes nil)
(fgl::def-fgl-thm est-first ; no carry word: the estimate is the leading bits
  :hyp (and (unsigned-byte-p 71 ws))
  :concl (and (implies (<= (one) ws) (<= 8 (est ws 0))) (implies (< ws (one)) (and (<= 0 (est ws 0)) (< (est ws 0) 8))) (equal (wval ws 0) ws))
  :rule-classes nil)
