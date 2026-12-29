; srt.lisp
;
; Purpose: Radix-4 division and square root on integers: digit selection, and one step keeps the invariant
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "rtl/rel11/lib/top" :dir :system)
(local (include-book "arithmetic-5/top" :dir :system))

; All numbers are integers in units of 2^-70.
(defmacro one () (expt 2 70))

; Digit selection.  e is the residual cut to units of 1/8, too low by less than 3/16.  a is the three bits after the
; leading one of the divisor, or of the root so far.  The first two digits of a root (j = 0 and 1) use fixed limits.
(defund limit (i a)
  (nth a (case i (2 '(12 14 16 17 18 20 22 23)) (1 '(4 4 6 6 6 8 8 8)) (0 '(-4 -4 -6 -6 -6 -8 -8 -8)) (otherwise '(-13 -14 -16 -17 -18 -20 -22 -23)))))
(defund sel (op j a e)
  (if (and (= op 1) (<= j 1))
      (cond ((<= 20 e) 2) ((<= (if (= j 0) 0 8) e) 1) ((<= (if (= j 0) 0 -8) e) 0) ((<= -20 e) -1) (t -2))
    (cond ((<= (limit 2 a) e) 2) ((<= (limit 1 a) e) 1) ((<= (limit 0 a) e) 0) ((<= (limit -1 a) e) -1) (t -2))))

; Before digit j the digits so far make q, a multiple of 4k, where k = 4^-j is the weight of digit j.  s is 4^j times
; what is left:  s k = x - q d  for a quotient,  s k = x - q^2  for a root.
(defund kk (j) (expt 2 (- 70 (* 2 j))))
(defund div-inv (j s q x d)
  (and (integerp s) (integerp q)
       (equal (* s (kk j)) (- (* x (one)) (* q d)))
       (<= (* -8 d) (* 3 s)) (<= (* 3 s) (* 8 d))
       (if (= j 0) (and (= q 0) (= s x))
         (and (< 0 q) (<= q (* 2 (one))) (integerp (/ q (* 4 (kk j))))))))
(defund root-inv (j s q x)
  (and (integerp s) (integerp q)
       (equal (* s (kk j)) (- (* x (one)) (* q q)))
       (if (= j 0) (and (= q 0) (= s x))
         (and (<= (+ (* -48 q) (* 64 (kk j))) (* 9 s)) (<= (* 9 s) (+ (* 48 q) (* 64 (kk j))))
              (<= (/ (one) 2) q) (<= q (one)) (integerp (/ q (* 4 (kk j))))))))
; What the hardware knows: the truncated residual and the leading bits
(defund est-ok (e s) (and (integerp e) (<= (* e (/ (one) 8)) s) (< s (+ (* e (/ (one) 8)) (* 3 (/ (one) 16))))))
(defund dbits-ok (a d) (and (natp a) (< a 8) (<= (+ (one) (* a (/ (one) 8))) d) (< d (+ (one) (* (1+ a) (/ (one) 8))))))
(defund qbits-ok (a q) (and (natp a) (< a 8)
                            (if (= q (one)) (= a 7) (and (<= (+ (/ (one) 2) (* a (/ (one) 16))) q) (< q (+ (/ (one) 2) (* (1+ a) (/ (one) 16))))))))

(local (defthm a-cases (implies (and (natp a) (< a 8)) (or (= a 0) (= a 1) (= a 2) (= a 3) (= a 4) (= a 5) (= a 6) (= a 7))) :rule-classes nil))
(defthm kk-step
  (implies (and (natp j) (< j 28)) (and (posp (kk (+ 1 j))) (equal (kk j) (* 4 (kk (+ 1 j)))) (<= (kk j) (one)) (posp (kk j))
             (implies (<= 1 j) (<= (kk j) (/ (one) 4))) (implies (<= 2 j) (<= (kk j) (/ (one) 16)))
             (equal (kk 0) (one)) (equal (kk 1) (/ (one) 4))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable kk) :use ((:instance (:theorem (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))) (a (- 70 (* 2 j))) (b 68))
      (:instance (:theorem (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))) (a (- 70 (* 2 j))) (b 66))
      (:instance (:theorem (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))) (a (- 70 (* 2 j))) (b 70)))
      )))

; Division: the digit keeps the residual in bounds.
(defthm div-contain
  (implies (and (integerp s) (integerp d) (est-ok e s) (dbits-ok a d) (<= (* -8 d) (* 3 s)) (<= (* 3 s) (* 8 d)))
           (let ((s1 (* 4 (- s (* (sel 0 j a e) d)))))
             (and (<= (* -8 d) (* 3 s1)) (<= (* 3 s1) (* 8 d)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable est-ok dbits-ok sel limit) :use a-cases)))
; Square root, digits after the second.  This needs more than the truncated values: the root so far is a multiple of 4k,
; so it is at least 4k below the next table column; before digit 2 it is 1/2, 3/4 or 1; and at exactly 1/2 the residual is
; not negative.  Without these facts the limits 12 and -13 of column 0 would be too low.
(defund grid (q k) ; what being a multiple of 4k gives
  (if (= k (/ (one) 16)) (or (= q (/ (one) 2)) (= q (* 3/4 (one))) (= q (one)))
    (and (<= k (/ (one) 64)) (or (= q (/ (one) 2)) (<= (+ (/ (one) 2) (* 4 k)) q)) (or (= q (one)) (<= q (- (one) (* 4 k)))))))
(defund below-next (a q k) (or (= q (one)) (= k (/ (one) 16)) (<= (+ q (* 4 k)) (+ (/ (one) 2) (* (1+ a) (/ (one) 16))))))
(defthm root-contain
  (implies (and (integerp s) (integerp q) (integerp k) (< 0 k) (est-ok e s) (qbits-ok a q) (grid q k) (below-next a q k) (<= 2 j) (integerp j)
                (<= (+ (* -48 q) (* 64 k)) (* 9 s)) (<= (* 9 s) (+ (* 48 q) (* 64 k)))
                (implies (= q (/ (one) 2)) (<= 0 s)))
           (let* ((u (sel 1 j a e)) (s1 (* 4 (- s (+ (* 2 u q) (* u u k))))) (q1 (+ q (* u k))))
             (and (<= (+ (* -48 q1) (* 16 k)) (* 9 s1)) (<= (* 9 s1) (+ (* 48 q1) (* 16 k))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable est-ok qbits-ok sel limit grid below-next) :use a-cases)))
; Second digit of a root: the root so far is 1.
(defthm root-contain-1
  (implies (and (integerp s) (est-ok e s) (<= (* -3 (one)) s) (< s 0))
           (let* ((q (one)) (k (/ (one) 4)) (u (sel 1 1 a e)) (s1 (* 4 (- s (+ (* 2 u q) (* u u k))))) (q1 (+ q (* u k))))
             (and (<= (+ (* -48 q1) (* 16 k)) (* 9 s1)) (<= (* 9 s1) (+ (* 48 q1) (* 16 k))) (<= u 0) (<= -2 u))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable est-ok sel limit))))
; The result stays in range, and a zero residual gives digit 0.
(defthm sel-range (and (integerp (sel op j a e)) (<= -2 (sel op j a e)) (<= (sel op j a e) 2)) :hints (("Goal" :in-theory (enable sel)))
  :rule-classes ((:rewrite) (:linear :corollary (<= -2 (sel op j a e))) (:linear :corollary (<= (sel op j a e) 2)) (:type-prescription :corollary (integerp (sel op j a e)))))
(defthm sel-signs
  (implies (and (natp a) (< a 8) (est-ok e s) (integerp s) (or (= op 0) (<= 1 j)) (natp j))
           (and (implies (<= 0 s) (<= 0 (sel op j a e))) (implies (< s 0) (<= (sel op j a e) 0)) (implies (= s 0) (= (sel op j a e) 0))
                (implies (and (= op 0) (<= 8 e)) (<= 1 (sel op j a e)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable est-ok sel limit) :use a-cases)))

(local (defthm mult-gap (implies (and (integerp m) (integerp n) (posp c) (< (* m c) (* n c))) (<= (+ (* m c) c) (* n c))) :rule-classes nil
  :hints (("Goal" :nonlinearp t :use ((:instance (:theorem (implies (and (integerp a) (integerp b) (< a b)) (<= (1+ a) b))) (a m) (b n)))))))
(local (defthm gap (implies (and (integerp a) (integerp b) (posp c) (integerp (/ a c)) (integerp (/ b c)) (< a b)) (<= (+ a c) b)) :rule-classes nil
  :hints (("Goal" :use ((:instance mult-gap (m (/ a c)) (n (/ b c))))))))
(local (defthm k-div-1 (implies (and (natp j) (<= 1 j) (< j 28)) (and (integerp (/ (one) (* 4 (kk j)))) (implies (<= 2 j) (integerp (/ (/ (one) 2) (* 4 (kk j)))))
     (implies (<= 3 j) (and (<= (kk j) (/ (one) 64)) (integerp (/ (/ (one) 16) (* 4 (kk j)))))) (integerp (/ (* 2 (one)) (* 4 (kk j))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable kk) :use ((:instance (:theorem (implies (natp n) (integerp (expt 2 n)))) (n (- (* 2 j) 2))) (:instance (:theorem (implies (natp n) (integerp (expt 2 n)))) (n (- (* 2 j) 1)))
     (:instance (:theorem (implies (natp n) (integerp (expt 2 n)))) (n (- (* 2 j) 3))) (:instance (:theorem (implies (natp n) (integerp (expt 2 n)))) (n (- (* 2 j) 6)))
     (:instance (:theorem (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))) (a (- 70 (* 2 j))) (b 64)))))))
(local (defthm int-sum (implies (and (integerp a) (integerp b)) (integerp (+ a b))) :rule-classes nil))
(local (defthm next-mult (implies (and (posp k) (integerp u) (integerp (/ q (* 4 k))) (rationalp q)) (integerp (/ (+ q (* u k)) k))) :rule-classes nil
  :hints (("Goal" :use ((:instance int-sum (a (* 4 (/ q (* 4 k)))) (b u)))))))
(local (defthm grid-ok
  (implies (and (integerp j) (<= 2 j) (< j 28) (integerp q) (<= (/ (one) 2) q) (<= q (one)) (integerp (/ q (* 4 (kk j)))) (qbits-ok a q))
           (and (grid q (kk j)) (below-next a q (kk j))))
  :rule-classes nil
  :hints (("Goal" :cases ((= j 2)) :in-theory (enable grid below-next qbits-ok))
          ("Subgoal 2" :use (k-div-1 kk-step a-cases (:instance gap (a (/ (one) 2)) (b q) (c (* 4 (kk j)))) (:instance gap (b (one)) (a q) (c (* 4 (kk j))))
              (:instance gap (a q) (b (+ (/ (one) 2) (* (1+ a) (/ (one) 16)))) (c (* 4 (kk j))))
              (:instance (:theorem (implies (and (integerp x) (integerp n)) (integerp (* x n)))) (x (/ (/ (one) 16) (* 4 (kk j)))) (n (+ 9 a)))))
          ("Subgoal 1" :in-theory (enable grid below-next qbits-ok kk) :use ((:instance gap (a (/ (one) 2)) (b q) (c (* 1/4 (one)))) (:instance gap (a (* 3/4 (one))) (b q) (c (* 1/4 (one)))) (:instance gap (b (* 3/4 (one))) (a q) (c (* 1/4 (one)))))))))

; One step keeps the invariant.  The first residual has no carry word, so its truncated value is exact: at least 8.
(local (defthm div-eq (implies (and (equal (* s 4 k1) (- (* x n) (* q d)))) (equal (* 4 (- s (* u d)) k1) (- (* x n) (* (+ q (* u 4 k1)) d)))) :rule-classes nil))
(local (defthm root-eq (implies (and (equal (* s 4 k1) (- (* x n) (* q q)))) (equal (* 4 (- s (+ (* 2 u q) (* u u 4 k1))) k1) (- (* x n) (* (+ q (* u 4 k1)) (+ q (* u 4 k1)))))) :rule-classes nil))
(local (defthm uk (implies (and (posp k) (integerp u) (<= -2 u) (<= u 2))
    (and (<= (* -2 k) (* u k)) (<= (* u k) (* 2 k)) (integerp (* u k)) (implies (<= u 0) (<= (* u k) 0)) (implies (<= 0 u) (<= 0 (* u k))) (implies (<= 1 u) (<= k (* u k)))))
  :rule-classes nil
  :hints (("Goal" :cases ((= u -2) (= u -1) (= u 0) (= u 1) (= u 2))))))
; the new result stays in range
(local (defthm range-abs
  (implies (and (integerp w) (posp k) (<= (* -2 k) w) (<= w (* 2 k)) (implies (<= u 0) (<= w 0)) (implies (<= 0 u) (<= 0 w))
                (integerp q) (integerp lo) (integerp hi) (<= lo q) (<= q hi) (implies (< lo q) (<= (+ lo (* 4 k)) q)) (implies (< q hi) (<= (+ q (* 4 k)) hi))
                (implies (= q lo) (<= 0 u)) (implies (= q hi) (<= u 0)))
           (and (integerp (+ q w)) (<= lo (+ q w)) (<= (+ q w) hi) (implies (< lo q) (< lo (+ q w)))))
  :rule-classes nil))
(local (defthm range-step
  (implies (and (posp k) (integerp u) (<= -2 u) (<= u 2) (integerp q) (integerp lo) (integerp hi) (<= lo q) (<= q hi) (implies (< lo q) (<= (+ lo (* 4 k)) q)) (implies (< q hi) (<= (+ q (* 4 k)) hi))
                (implies (= q lo) (<= 0 u)) (implies (= q hi) (<= u 0)))
           (and (integerp (+ q (* u k))) (<= lo (+ q (* u k))) (<= (+ q (* u k)) hi) (implies (< lo q) (< lo (+ q (* u k))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (theory 'minimal-theory) :use (uk (:instance range-abs (w (* u k))))))))
(local (defthm div-sign (implies (and (= q (* 2 (one))) (integerp d) (<= (one) d) (integerp x) (< x (* 2 (one))) (posp k) (integerp s) (equal (* s k) (- (* x (one)) (* q d)))) (< s 0))
  :rule-classes nil :hints (("Goal" :nonlinearp t))))
(local (defthm root-sign (implies (and (integerp x) (<= (/ (one) 4) x) (< x (one)) (posp k) (integerp s) (equal (* s k) (- (* x (one)) (* q q)))) (and (implies (= q (one)) (< s 0)) (implies (= q (/ (one) 2)) (<= 0 s))))
  :rule-classes nil :hints (("Goal" :nonlinearp t))))
(local (defthm div-inv-open (implies (div-inv j s q x d) (and (integerp s) (integerp q) (equal (* s (kk j)) (- (* x (one)) (* q d))) (<= (* -8 d) (* 3 s)) (<= (* 3 s) (* 8 d))
     (implies (= j 0) (and (= q 0) (= s x))) (implies (not (= j 0)) (and (< 0 q) (<= q (* 2 (one))) (integerp (/ q (* 4 (kk j)))))))) :rule-classes nil :hints (("Goal" :in-theory (enable div-inv)))))
(local (defthm div-inv-close (implies (and (integerp s) (integerp q) (equal (* s (kk j)) (- (* x (one)) (* q d))) (<= (* -8 d) (* 3 s)) (<= (* 3 s) (* 8 d)) (natp j) (not (= j 0)) (< 0 q) (<= q (* 2 (one))) (integerp (/ q (* 4 (kk j)))))
     (div-inv j s q x d)) :rule-classes nil :hints (("Goal" :in-theory (enable div-inv)))))
(defthm div-step-0
  (implies (and (integerp x) (integerp d) (<= (one) x) (< x (* 2 (one))) (<= (one) d) (< d (* 2 (one))) (est-ok e x) (dbits-ok a d) (<= 8 e) (div-inv 0 s q x d))
           (div-inv 1 (* 4 (- s (* (sel 0 0 a e) d))) (+ q (* (sel 0 0 a e) (kk 0))) x d))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (div-inv dbits-ok kk) (sel))
           :use ((:instance div-contain (s x) (j 0)) (:instance sel-signs (op 0) (s x) (j 0)) sel-range (:instance uk (u (sel 0 0 a e)) (k (one)))))))
; the equations and types that the join needs, with the weight k = 4 k1
(local (defthm glue-1
  (implies (and (div-inv j s q x d) (natp j) (< j 28) (not (= j 0)) (integerp d) (integerp (sel 0 j a e)))
           (let ((s1 (* 4 (- s (* (sel 0 j a e) d)))) (q1 (+ q (* (sel 0 j a e) (kk j)))))
             (and (integerp s1) (integerp q1) (natp (+ 1 j)) (not (= (+ 1 j) 0)) (equal (* s1 (kk (+ 1 j))) (- (* x (one)) (* q1 d)))
                  (integerp (/ 0 (* 4 (kk j)))) (integerp 0) (posp (* 4 (kk j))) (equal (+ 0 (* 4 (kk j))) (* 4 (kk j)))
                  (implies (integerp (/ q1 (kk j))) (integerp (/ q1 (* 4 (kk (+ 1 j)))))) (integerp (* 2 (one))) (implies (< 0 q) (<= 0 q)) (implies (< 0 q) (not (= q 0))) (rationalp q))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable sel) :use (div-inv-open kk-step (:instance div-eq (k1 (kk (+ 1 j))) (u (sel 0 j a e)) (n (one))))))))
(defthm div-step
  (implies (and (natp j) (< j 28) (div-inv j s q x d) (integerp x) (integerp d) (<= (one) x) (< x (* 2 (one))) (<= (one) d) (< d (* 2 (one)))
                (est-ok e s) (dbits-ok a d) (implies (= j 0) (<= 8 e)))
           (div-inv (1+ j) (* 4 (- s (* (sel 0 j a e) d))) (+ q (* (sel 0 j a e) (kk j))) x d))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= j 0)))
          ("Subgoal 1" :in-theory '((:e binary-+) (:e natp)) :use (div-step-0 (:instance div-inv-open (j 0))))
          ("Subgoal 2" :in-theory (union-theories (theory 'minimal-theory) '(natp posp dbits-ok (:e binary-*) (:e unary--) (:e expt) (:e binary-+) (:e <) (:e integerp) (:e not)))
           :use (div-inv-open (:instance div-inv-close (j (+ 1 j)) (s (* 4 (- s (* (sel 0 j a e) d)))) (q (+ q (* (sel 0 j a e) (kk j)))))
                 div-contain kk-step k-div-1 (:instance sel-signs (op 0)) (:instance sel-range (op 0)) glue-1
                 (:instance next-mult (k (kk j)) (u (sel 0 j a e))) (:instance div-sign (k (kk j)))
                 (:instance range-step (lo 0) (hi (* 2 (one))) (u (sel 0 j a e)) (k (kk j)))
                 (:instance gap (a 0) (b q) (c (* 4 (kk j)))) (:instance gap (a q) (b (* 2 (one))) (c (* 4 (kk j))))))))
(local (defthm root-inv-open (implies (root-inv j s q x) (and (integerp s) (integerp q) (equal (* s (kk j)) (- (* x (one)) (* q q)))
     (implies (= j 0) (and (= q 0) (= s x)))
     (implies (not (= j 0)) (and (<= (+ (* -48 q) (* 64 (kk j))) (* 9 s)) (<= (* 9 s) (+ (* 48 q) (* 64 (kk j)))) (<= (/ (one) 2) q) (<= q (one)) (integerp (/ q (* 4 (kk j)))))))) :rule-classes nil :hints (("Goal" :in-theory (enable root-inv)))))
(local (defthm root-inv-close (implies (and (integerp s) (integerp q) (equal (* s (kk j)) (- (* x (one)) (* q q))) (natp j) (not (= j 0))
     (<= (+ (* -48 q) (* 64 (kk j))) (* 9 s)) (<= (* 9 s) (+ (* 48 q) (* 64 (kk j)))) (<= (/ (one) 2) q) (<= q (one)) (integerp (/ q (* 4 (kk j)))))
     (root-inv j s q x)) :rule-classes nil :hints (("Goal" :in-theory (enable root-inv)))))
(local (defthm root-step-0
  (implies (and (integerp x) (<= (/ (one) 4) x) (< x (one)) (root-inv 0 s q x) (integerp e) (<= 0 e) (< e 8))
           (root-inv 1 (* 4 (- s (+ (* 2 (sel 1 0 a e) q) (* (sel 1 0 a e) (sel 1 0 a e) (kk 0))))) (+ q (* (sel 1 0 a e) (kk 0))) x))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable root-inv sel kk)))))
(local (defthm root-is-1 (implies (root-inv 1 s q x) (= q (one))) :rule-classes nil
  :hints (("Goal" :in-theory (enable root-inv kk) :use ((:instance gap (a (/ q (one))) (b 1) (c 1)))))))
(local (defthm u-cases (implies (and (integerp u) (<= -2 u) (<= u 0)) (or (= u -2) (= u -1) (= u 0))) :rule-classes nil))
(local (defthm root-1-low (implies (and (root-inv 1 s q x) (integerp x) (<= (/ (one) 4) x)) (<= (* -3 (one)) s)) :rule-classes nil
  :hints (("Goal" :in-theory (enable root-inv kk) :use root-is-1))))
(local (defthm root-step-1
  (implies (and (integerp x) (<= (/ (one) 4) x) (< x (one)) (root-inv 1 s (one) x) (est-ok e s))
           (root-inv 2 (* 4 (- s (+ (* 2 (sel 1 1 a e) (one)) (* (sel 1 1 a e) (sel 1 1 a e) (kk 1))))) (+ (one) (* (sel 1 1 a e) (kk 1))) x))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (root-inv kk) (sel)) :use (root-contain-1 (:instance u-cases (u (sel 1 1 a e))))))))
(local (defthm glue-2
  (implies (and (root-inv j s q x) (natp j) (< j 28) (<= 2 j) (integerp (sel 1 j a e)))
           (let ((s1 (* 4 (- s (+ (* 2 (sel 1 j a e) q) (* (sel 1 j a e) (sel 1 j a e) (kk j)))))) (q1 (+ q (* (sel 1 j a e) (kk j)))))
             (and (integerp s1) (integerp q1) (natp (+ 1 j)) (not (= (+ 1 j) 0)) (not (= j 0)) (<= 1 j) (integerp j) (equal (* s1 (kk (+ 1 j))) (- (* x (one)) (* q1 q1)))
                  (posp (* 4 (kk j))) (integerp (kk j)) (< 0 (kk j)) (equal (* 16 (kk j)) (* 64 (kk (+ 1 j)))) (integerp (/ (one) 2)) (integerp (one))
                  (implies (integerp (/ q1 (kk j))) (integerp (/ q1 (* 4 (kk (+ 1 j)))))) (implies (not (= q (/ (one) 2))) (implies (<= (/ (one) 2) q) (< (/ (one) 2) q)))
                  (implies (< (/ (one) 2) q) (not (= q (/ (one) 2)))) (rationalp q))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable sel) :use (root-inv-open kk-step (:instance root-eq (k1 (kk (+ 1 j))) (u (sel 1 j a e)) (n (one))))))))
(local (defthm lt-ne (implies (and (rationalp q) (rationalp h) (<= q h) (not (= q h))) (< q h)) :rule-classes nil))
(local (defthm root-step-2
  (implies (and (natp j) (< j 28) (<= 2 j) (root-inv j s q x) (integerp x) (<= (/ (one) 4) x) (< x (one)) (est-ok e s) (qbits-ok a q))
           (root-inv (+ 1 j) (* 4 (- s (+ (* 2 (sel 1 j a e) q) (* (sel 1 j a e) (sel 1 j a e) (kk j))))) (+ q (* (sel 1 j a e) (kk j))) x))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp posp qbits-ok (:e binary-*) (:e unary--) (:e expt) (:e binary-+) (:e <) (:e integerp) (:e not) (:e =) (:e equal) (:e unary-/) (:e rationalp)))
           :use (root-inv-open (:instance root-inv-close (j (+ 1 j)) (s (* 4 (- s (+ (* 2 (sel 1 j a e) q) (* (sel 1 j a e) (sel 1 j a e) (kk j)))))) (q (+ q (* (sel 1 j a e) (kk j)))))
                 (:instance root-contain (k (kk j))) kk-step k-div-1 grid-ok (:instance sel-signs (op 1)) (:instance sel-range (op 1)) glue-2
                 (:instance next-mult (k (kk j)) (u (sel 1 j a e))) (:instance root-sign (k (kk j)))
                 (:instance range-step (lo (/ (one) 2)) (hi (one)) (u (sel 1 j a e)) (k (kk j)))
                 (:instance gap (a (/ (one) 2)) (b q) (c (* 4 (kk j)))) (:instance gap (a q) (b (one)) (c (* 4 (kk j)))))))))
(local (defthm j-big (implies (and (natp j) (not (= j 0)) (not (= j 1))) (<= 2 j)) :rule-classes nil))
(defthm root-step
  (implies (and (natp j) (< j 28) (root-inv j s q x) (integerp x) (<= (/ (one) 4) x) (< x (one)) (est-ok e s) (implies (<= 2 j) (qbits-ok a q))
                (implies (= j 0) (and (<= 0 e) (< e 8))))
           (root-inv (+ 1 j) (* 4 (- s (+ (* 2 (sel 1 j a e) q) (* (sel 1 j a e) (sel 1 j a e) (kk j))))) (+ q (* (sel 1 j a e) (kk j))) x))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= j 0) (= j 1) (<= 2 j)) :in-theory (union-theories (theory 'minimal-theory) '((:e binary-+) (:e natp) (:e <) est-ok))
           :use (root-step-0 root-step-1 root-step-2 (:instance root-is-1) j-big))))

; Table entries that no operand can reach, although the table has them.  The first digit of a quotient is 1 or 2.  The
; first digit of a root is 1 and the second is 0, -1 or -2.  A root so far of 1 (column 7) never takes a positive digit,
; and a root so far of one half never takes a negative one.
(defthm first-quotient-digit (implies (and (natp a) (< a 8) (<= 8 e)) (<= 1 (sel 0 0 a e))) :rule-classes nil
  :hints (("Goal" :in-theory (enable sel limit) :use a-cases)))
(defthm first-root-digit (implies (and (integerp e) (<= 0 e) (< e 8)) (= (sel 1 0 a e) 1)) :rule-classes nil :hints (("Goal" :in-theory (enable sel))))
(defthm second-root-digit
  (implies (and (root-inv 1 s q x) (integerp x) (<= (/ (one) 4) x) (< x (one)) (est-ok e s)) (<= (sel 1 1 a e) 0))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:e binary-+) (:e natp) (:e <) (:e =) (:e binary-*) (:e unary--) (:e expt) (:e unary-/) (:e not) posp))
           :use (root-is-1 root-contain-1 (:instance root-inv-open (j 1)) (:instance kk-step (j 1)) (:instance root-sign (k (kk 1))) root-1-low))))
(local (defthm to-29 (implies (and (integerp j) (<= 2 j)) (and (natp j) (<= 1 j) (not (= j 0)))) :rule-classes nil))
(defthm root-column-7
  (implies (and (integerp j) (<= 2 j) (< j 28) (root-inv j s (one) x) (integerp x) (<= (/ (one) 4) x) (< x (one)) (est-ok e s)) (<= (sel 1 j 7 e) 0))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:e binary-+) (:e natp) (:e <) (:e =) (:e expt)))
           :use (to-29 kk-step (:instance root-inv-open (q (one))) (:instance root-sign (k (kk j)) (q (one))) (:instance sel-signs (op 1) (a 7))))))
(defthm root-column-0-at-half
  (implies (and (integerp j) (<= 2 j) (< j 28) (root-inv j s (/ (one) 2) x) (integerp x) (<= (/ (one) 4) x) (< x (one)) (est-ok e s)) (<= 0 (sel 1 j 0 e)))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:e binary-+) (:e natp) (:e <) (:e =) (:e expt) (:e unary-/) (:e binary-*)))
           :use (to-29 kk-step (:instance root-inv-open (q (/ (one) 2))) (:instance root-sign (k (kk j)) (q (/ (one) 2))) (:instance sel-signs (op 1) (a 0))))))
