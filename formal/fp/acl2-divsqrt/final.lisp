; final.lisp
;
; Purpose: From the last residual to the rounded result: floor and sticky bit of the exact quotient or root
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "srt")
(include-book "rvdiv")
(include-book "../acl2/karith")
(local (include-book "arithmetic-5/top" :dir :system))

; After the last digit: the residual's sign chooses q or q minus one unit (4k), and zero means exact.
(defund qfin (s q j) (if (< s 0) (- q (* 4 (kk j))) q))
(local (defthm k-small (implies (and (natp j) (<= 2 j) (<= j 28)) (and (posp (kk j)) (<= (* 16 (kk j)) (one)) (integerp (/ (/ (one) 2) (* 4 (kk j)))))) :rule-classes nil
  :hints (("Goal" :in-theory (enable kk) :use ((:instance (:theorem (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))) (a (- 74 (* 2 j))) (b 70))
      (:instance (:theorem (implies (natp n) (integerp (expt 2 n)))) (n (- (* 2 j) 3))))))))
(local (defthm neg-ok (implies (and (posp k) (posp d) (integerp s) (< s 0) (<= (* -8 d) (* 3 s))) (and (< 0 (+ (* s k) (* 4 k d))) (< (* s k) 0))) :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm pos-ok (implies (and (posp k) (posp d) (integerp s) (<= 0 s) (<= (* 3 s) (* 8 d))) (and (<= 0 (* s k)) (< (* s k) (* 4 k d)) (iff (= (* s k) 0) (= s 0)))) :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm div-enc
  (implies (and (natp j) (<= 2 j) (<= j 28) (div-inv j s q x d) (integerp x) (integerp d) (<= (one) d))
           (let ((qf (qfin s q j)) (g (* 4 (kk j))))
             (and (integerp qf) (integerp (/ qf g)) (<= (* qf d) (* x (one))) (< (* x (one)) (* (+ qf g) d)) (iff (= (* qf d) (* x (one))) (= s 0)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (enable div-inv qfin) :use (k-small (:instance neg-ok (k (kk j))) (:instance pos-ok (k (kk j))))))))
(local (defthm neg-ok-2 (implies (and (posp k) (posp q) (integerp s) (< s 0) (<= (+ (* -48 q) (* 64 k)) (* 9 s)) (<= (* 4 k) q)) (and (< 0 (+ (* s k) (* 8 k q) (* -16 k k))) (< (* s k) 0))) :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm pos-ok-2 (implies (and (posp k) (posp q) (integerp s) (<= 0 s) (<= (* 9 s) (+ (* 48 q) (* 64 k)))) (and (<= 0 (* s k)) (< (* s k) (+ (* 8 k q) (* 16 k k))) (iff (= (* s k) 0) (= s 0)))) :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm root-enc
  (implies (and (natp j) (<= 2 j) (<= j 28) (root-inv j s q x) (integerp x))
           (let ((qf (qfin s q j)) (g (* 4 (kk j))))
             (and (integerp qf) (integerp (/ qf g)) (<= (* qf qf) (* x (one))) (< (* x (one)) (* (+ qf g) (+ qf g))) (iff (= (* qf qf) (* x (one))) (= s 0)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (enable root-inv qfin) :use (k-small (:instance neg-ok-2 (k (kk j))) (:instance pos-ok-2 (k (kk j))))))))

; Sizes: n = qfin / 4k is the result as an integer.  It has at least 2j-2 bits.
(defund qint (s q j) (/ (qfin s q j) (* 4 (kk j))))
(local (defthm gap-1 (implies (and (integerp (/ a g)) (integerp (/ b g)) (posp g) (integerp a) (integerp b) (< a (+ b g))) (<= a b)) :rule-classes nil
  :hints (("Goal" :nonlinearp t :cases ((< (/ a g) (+ (/ b g) 1)))))))
(local (defthm lo-div (implies (and (integerp qf) (posp g) (integerp x) (integerp d) (<= (one) x) (< x (* 2 (one))) (<= (one) d) (< d (* 2 (one))) (<= (* qf d) (* x (one))) (< (* x (one)) (* (+ qf g) d)))
     (and (< (/ (one) 2) (+ qf g)) (< qf (* 2 (one))))) :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm lo-root (implies (and (integerp qf) (posp g) (integerp x) (<= (/ (one) 4) x) (< x (one)) (<= 0 (+ qf g)) (<= (* qf qf) (* x (one))) (< (* x (one)) (* (+ qf g) (+ qf g))))
     (and (< (/ (one) 2) (+ qf g)) (< qf (one)))) :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm kk-is (implies (and (natp j) (<= 2 j) (<= j 28)) (and (equal (* 4 (kk j)) (expt 2 (- 72 (* 2 j)))) (equal (/ (* 4 (kk j))) (expt 2 (- (* 2 j) 72))))) :rule-classes nil
  :hints (("Goal" :in-theory (enable kk)))))
(local (defthm n-sizes (implies (and (natp j) (<= 2 j) (<= j 28) (integerp (* qf (expt 2 (- (* 2 j) 72)))) (<= (/ (one) 2) qf) (integerp qf))
     (let ((n (* qf (expt 2 (- (* 2 j) 72)))))
       (and (posp n) (<= (expt 2 (- (* 2 j) 3)) n) (implies (< qf (* 2 (one))) (< n (expt 2 (- (* 2 j) 1)))) (equal (* n (expt 2 (- 72 (* 2 j)))) qf)))) :rule-classes nil
  :hints (("Goal" :nonlinearp t :use ((:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (<= a b)) (<= (* a c) (* b c)))) (a (/ (one) 2)) (b qf) (c (expt 2 (- (* 2 j) 72))))
      (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (< a b)) (< (* a c) (* b c)))) (a qf) (b (* 2 (one))) (c (expt 2 (- (* 2 j) 72)))))))))
(defthm div-qint
  (implies (and (natp j) (<= 2 j) (<= j 28) (div-inv j s q x d) (integerp x) (<= (one) x) (< x (* 2 (one))) (integerp d) (<= (one) d) (< d (* 2 (one))))
           (let ((n (qint s q j)) (g (expt 2 (- 72 (* 2 j)))))
             (and (posp n) (<= (expt 2 (- (* 2 j) 3)) n) (< n (expt 2 (- (* 2 j) 1))) (equal (qfin s q j) (* n g))
                  (<= (* n g d) (* x (one))) (< (* x (one)) (* (1+ n) g d)) (iff (= (* n g d) (* x (one))) (= s 0)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (qint) (kk qfin))
           :use (div-enc kk-is k-small (:instance lo-div (qf (qfin s q j)) (g (* 4 (kk j)))) (:instance n-sizes (qf (qfin s q j))) (:instance gap-1 (a (/ (one) 2)) (b (qfin s q j)) (g (* 4 (kk j))))))))
(local (defthm root-nn (implies (and (natp j) (<= 2 j) (<= j 28) (root-inv j s q x)) (<= 0 (+ (qfin s q j) (* 4 (kk j))))) :rule-classes nil
  :hints (("Goal" :in-theory (enable root-inv qfin) :use k-small))))
(local (defthm root-qint-a
  (implies (and (natp j) (<= 2 j) (<= j 28) (root-inv j s q x) (integerp x) (<= (/ (one) 4) x) (< x (one)))
           (let ((n (qint s q j)) (g (expt 2 (- 72 (* 2 j)))))
             (and (posp n) (<= (expt 2 (- (* 2 j) 3)) n) (< (* n g) (one)) (equal (qfin s q j) (* n g)) (equal (* n g) (qfin s q j)) (equal (* 4 (kk j)) g))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (qint) (kk qfin))
           :use (root-enc root-nn kk-is k-small (:instance lo-root (qf (qfin s q j)) (g (* 4 (kk j)))) (:instance n-sizes (qf (qfin s q j))) (:instance gap-1 (a (/ (one) 2)) (b (qfin s q j)) (g (* 4 (kk j)))))))))
(local (defthm root-alg
  (implies (and (acl2-numberp n) (acl2-numberp g) (equal (* n g) qf) (equal g2 g) (<= (* qf qf) a) (< a (* (+ qf g2) (+ qf g2))) (iff (= (* qf qf) a) (= s 0)))
           (and (<= (* n g n g) a) (< a (* (1+ n) g (1+ n) g)) (iff (= (* n g n g) a) (= s 0))))
  :rule-classes nil))
(local (defthm num-types (implies (posp n) (acl2-numberp n)) :rule-classes nil))
(defthm root-qint
  (implies (and (natp j) (<= 2 j) (<= j 28) (root-inv j s q x) (integerp x) (<= (/ (one) 4) x) (< x (one)))
           (let ((n (qint s q j)) (g (expt 2 (- 72 (* 2 j)))))
             (and (posp n) (<= (expt 2 (- (* 2 j) 3)) n) (< (* n g) (one)) (equal (qfin s q j) (* n g))
                  (<= (* n g n g) (* x (one))) (< (* x (one)) (* (1+ n) g (1+ n) g)) (iff (= (* n g n g) (* x (one))) (= s 0)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription)))
           :use (root-qint-a root-enc (:instance num-types (n (qint s q j)))
             (:instance root-alg (n (qint s q j)) (g (expt 2 (- 72 (* 2 j)))) (g2 (* 4 (kk j))) (qf (qfin s q j)) (a (* x (one))))))))
; Rounding a value that is n units, or strictly between n and n+1 units: one more bit stands for the rest
(local (defthm md-common (implies (and (natp md) (<= md 4)) (common-mode-p (rv-mode md))) :rule-classes nil
  :hints (("Goal" :cases ((= md 0) (= md 1) (= md 2) (= md 3) (= md 4)) :in-theory (enable common-mode-p ieee-rounding-mode-p rv-mode)))))
(defthm close-round
  (implies (and (stdfmt f) (natp md) (<= md 4) (bitp s) (posp n) (integerp j) (rationalp a) (bitp stk)
                (if (= stk 0) (= a (* n (expt 2 j))) (and (<= (prec f) (expo n)) (< (* n (expt 2 j)) a) (< a (* (1+ n) (expt 2 j))))))
           (equal (rv-round (* (if (= s 1) -1 1) a) (rv-mode md) f) (jround s (+ (* 2 n) stk) (1- j) md f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable rv-round-is jround stdfmt prec rv-mode)
           :use (md-common (:instance rv-round-is (m (+ (* 2 n) stk)) (e (1- j))) (:instance rv-round-interval (mode (rv-mode md)) (b (* (+ (* 2 n) 1) (expt 2 (1- j)))))))))
