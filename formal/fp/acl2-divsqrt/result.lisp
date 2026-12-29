; result.lisp
;
; Purpose: The rounded quotient and root of two register codes, from the divider invariant after the last digit
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "final")
(local (include-book "arithmetic-5/top" :dir :system))

; An operand as a 71-bit significand with its leading one on top, times a power of two
(defund nsig (x f) (mv-let (m j) (nrm (isig x f) 6 64) (declare (ignore j)) (ash m 7)))
(defund nexp (x f) (mv-let (m j) (nrm (isig x f) 6 64) (declare (ignore m)) (- (iex x f) (+ 7 j))))
(defund plain (x f) (and (not (nanp x f)) (not (infp x f)) (not (zerp x f))))
(local (defthm zerp-isig (implies (and (stdfmt f) (codep x f)) (equal (zerp x f) (= (isig x f) 0))) :rule-classes nil
  :hints (("Goal" :in-theory (e/d (zerp isig) (prec bias expw sigw width stdfmt)) :use mag-facts))))
(local (defthm expt-le (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b))) :rule-classes nil))
(local (defthm ash-7 (implies (integerp m) (equal (ash m 7) (* 128 m))) :rule-classes nil :hints (("Goal" :in-theory (enable ash)))))
(defthm norm-is
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (not (zerp x f)))
           (and (integerp (nsig x f)) (<= (one) (nsig x f)) (< (nsig x f) (* 2 (one))) (integerp (nexp x f)) (integerp (/ (nsig x f) 4)) (integerp (/ (nsig x f) 2))
                (equal (abs (decode x f)) (* (nsig x f) (expt 2 (nexp x f)))) (equal (decode x f) (* (if (= (sgnf x f) 1) -1 1) (nsig x f) (expt 2 (nexp x f)))) (bitp (sgnf x f))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (nsig nexp) (stdfmt prec isig iex nrm ash decode sgnf))
           :use (zerp-isig mag-facts decode-is-ival (:instance nrm-is (x (isig x f)) (n 6) (l 64)) (:instance expt-le (a (prec f)) (b 64)) (:instance ash-7 (m (mv-nth 0 (nrm (isig x f) 6 64))))))))

(local (defthm snan-nan (implies (snanp x f) (nanp x f)) :rule-classes nil :hints (("Goal" :in-theory (enable snanp)))))
(local (defthm sig-expo (implies (and (posp n) (integerp p) (integerp j) (<= (expt 2 (- (* 2 j) 3)) n) (<= (+ p 3) (* 2 j))) (<= p (expo n))) :rule-classes nil
  :hints (("Goal" :use ((:instance expo>= (x n) (n (- (* 2 j) 3))))))))
(local (defthm to-kround
  (implies (and (stdfmt f) (<= (prec f) 53) (natp md) (<= md 4) (bitp s) (posp n) (natp j) (<= 2 j) (<= j 28) (< n (expt 2 (- (* 2 j) 1))) (integerp e) (bitp stk))
           (equal (jround s (+ (* 2 n) stk) e md f) (kround s (+ (* 2 n) stk) e md f 6)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable stdfmt prec jround kround)
           :use ((:instance kround-is (m (+ (* 2 n) stk)) (n 6)) (:instance expt-le (a (- (* 2 j) 1)) (b 55)))))))

(local (defthm qv-1 (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c)) (and (iff (< (* a c) (* b c)) (< a b)) (iff (= (* a c) (* b c)) (= a b)))) :rule-classes nil))
(local (defthm quot-value
  (implies (and (integerp x) (integerp d) (< 0 d) (< 0 x) (posp n) (integerp j) (integerp e) (<= (* n (expt 2 (- 72 (* 2 j))) d) (* x (one))) (< (* x (one)) (* (1+ n) (expt 2 (- 72 (* 2 j))) d)))
           (and (<= (* n (expt 2 (+ 2 (* -2 j) e))) (* (/ x d) (expt 2 e))) (< (* (/ x d) (expt 2 e)) (* (1+ n) (expt 2 (+ 2 (* -2 j) e))))
                (iff (= (* n (expt 2 (+ 2 (* -2 j) e))) (* (/ x d) (expt 2 e))) (= (* n (expt 2 (- 72 (* 2 j))) d) (* x (one))))))
  :rule-classes nil
  :hints (("Goal" :use ((:instance qv-1 (a (* n (expt 2 (- 72 (* 2 j))) d)) (b (* x (one))) (c (/ (expt 2 e) (* d (one)))))
                        (:instance qv-1 (b (* (1+ n) (expt 2 (- 72 (* 2 j))) d)) (a (* x (one))) (c (/ (expt 2 e) (* d (one))))))))))

(local (defthm sgn-pick (implies (and (bitp a) (bitp b) (rationalp u) (rationalp v)) (equal (/ (* (if (= a 1) -1 1) u) (* (if (= b 1) -1 1) v)) (* (if (= (logxor a b) 1) -1 1) (/ u v)))) :rule-classes nil))
(local (defthm bitp-xor (implies (and (bitp a) (bitp b)) (bitp (logxor a b))) :rule-classes nil :hints (("Goal" :in-theory (enable bitp) :cases ((and (= a 0) (= b 0)) (and (= a 0) (= b 1)) (and (= a 1) (= b 0)) (and (= a 1) (= b 1)))))))
(local (defthm quot-exp-arith (implies (and (integerp a) (integerp b) (rationalp x) (rationalp d)) (equal (/ (* x (expt 2 a)) (* d (expt 2 b))) (* (/ x d) (expt 2 (- a b))))) :rule-classes nil))
(local (defthm e-arith (implies (and (integerp j) (integerp e)) (and (equal (1- (+ 2 (* -2 j) e)) (+ 1 (* -2 j) e)) (integerp (+ 2 (* -2 j) e)) (integerp (+ 1 (* -2 j) e)))) :rule-classes nil))
(defund stk (s) (if (= s 0) 0 1))
(local (defthm stk-bit (and (bitp (stk s)) (iff (= (stk s) 0) (= s 0))) :rule-classes nil :hints (("Goal" :in-theory (enable stk)))))
(local (defthm int-sub (implies (and (integerp a) (integerp b)) (integerp (- a b))) :rule-classes nil))
(local (defthm one-pos (< 0 (one)) :rule-classes nil))
(local (defthm pos-from (implies (and (integerp a) (<= (one) a)) (< 0 a)) :rule-classes nil))
(local (defthm qd-types (implies (and (integerp (nsig x f)) (integerp (nsig y f)) (integerp (nexp x f)) (integerp (nexp y f)))
  (and (rationalp (nsig x f)) (rationalp (nsig y f)) (rationalp (* (nsig x f) (expt 2 (nexp x f)))) (rationalp (* (nsig y f) (expt 2 (nexp y f)))))) :rule-classes nil))
(local (defthm qc-types (implies (and (integerp x) (integerp d) (integerp e)) (rationalp (* (/ x d) (expt 2 e)))) :rule-classes nil))
(local (defthm prec-int (implies (stdfmt f) (integerp (prec f))) :rule-classes nil :hints (("Goal" :use mag-facts :in-theory (disable stdfmt prec)))))
(local (defthm quot-decode
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (codep y f) (not (zerp x f)) (not (zerp y f)))
           (equal (/ (decode x f) (decode y f))
                  (* (if (= (logxor (sgnf x f) (sgnf y f)) 1) -1 1) (* (/ (nsig x f) (nsig y f)) (expt 2 (- (nexp x f) (nexp y f)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription)))
           :use (norm-is (:instance norm-is (x y)) qd-types
             (:instance sgn-pick (a (sgnf x f)) (b (sgnf y f)) (u (* (nsig x f) (expt 2 (nexp x f)))) (v (* (nsig y f) (expt 2 (nexp y f)))))
             (:instance quot-exp-arith (x (nsig x f)) (d (nsig y f)) (a (nexp x f)) (b (nexp y f))))))))
(local (defthm quot-close
  (implies (and (integerp x) (integerp d) (< 0 d) (< 0 x) (integerp e) (natp j) (<= 2 j) (<= j 28) (div-inv j s q x d) (<= (one) x) (< x (* 2 (one))) (<= (one) d) (< d (* 2 (one)))
                (stdfmt f) (or (= s 0) (<= (+ (prec f) 3) (* 2 j))))
           (let ((n (qint s q j)) (a (* (/ x d) (expt 2 e))) (i (+ 2 (* -2 j) e)))
             (and (posp n) (< n (expt 2 (- (* 2 j) 1))) (rationalp a) (integerp i)
                  (if (= (stk s) 0) (= a (* n (expt 2 i))) (and (<= (prec f) (expo n)) (< (* n (expt 2 i)) a) (< a (* (1+ n) (expt 2 i))))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp posp (:type-prescription expt) (:type-prescription rationalp-expt-type-prescription)))
           :use (div-qint stk-bit (:instance quot-value (n (qint s q j))) e-arith qc-types prec-int (:instance sig-expo (n (qint s q j)) (p (prec f))))))))
; Quotient.  s and q are the residual and result after j digits; j is enough for the precision unless s is zero.
(defthm div-a
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (codep y f) (natp md) (<= md 4) (not (zerp x f)) (not (zerp y f))
                (natp j) (<= 2 j) (<= j 28) (div-inv j s q (nsig x f) (nsig y f)) (or (= s 0) (<= (+ (prec f) 3) (* 2 j))))
           (equal (rv-round (/ (decode x f) (decode y f)) (rv-mode md) f)
                  (kround (logxor (sgnf x f) (sgnf y f)) (+ (* 2 (qint s q j)) (stk s)) (+ 1 (* -2 j) (- (nexp x f) (nexp y f))) md f 6)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(posp natp))
           :use (norm-is (:instance norm-is (x y)) quot-decode stk-bit (:instance bitp-xor (a (sgnf x f)) (b (sgnf y f))) one-pos
             (:instance pos-from (a (nsig x f))) (:instance pos-from (a (nsig y f)))
             (:instance quot-close (x (nsig x f)) (d (nsig y f)) (e (- (nexp x f) (nexp y f))))
             (:instance e-arith (e (- (nexp x f) (nexp y f)))) (:instance int-sub (a (nexp x f)) (b (nexp y f)))
             (:instance close-round (s (logxor (sgnf x f) (sgnf y f))) (n (qint s q j)) (stk (stk s)) (j (+ 2 (* -2 j) (- (nexp x f) (nexp y f)))) (a (* (/ (nsig x f) (nsig y f)) (expt 2 (- (nexp x f) (nexp y f))))))
             (:instance to-kround (s (logxor (sgnf x f) (sgnf y f))) (n (qint s q j)) (stk (stk s)) (e (+ 1 (* -2 j) (- (nexp x f) (nexp y f)))))))))

; Root.  The radicand is x * 2^e with x scaled by 1/2 or 1/4 so that the power of two is even.
(defund rhalf (x f) (1+ (floor (+ 70 (nexp x f)) 2)))
(defund rrad (x f) (if (= (mod (+ 70 (nexp x f)) 2) 0) (/ (nsig x f) 4) (/ (nsig x f) 2)))
(local (defthm half-of (implies (integerp e) (let ((h (1+ (floor e 2)))) (and (integerp h) (equal e (- (* 2 h) (if (= (mod e 2) 0) 2 1)))))) :rule-classes nil))
(local (defthm rrad-alg (implies (and (integerp h) (integerp e) (rationalp x) (equal (+ 70 e) (- (* 2 h) (if c 2 1)))) (equal (* x (expt 2 e)) (* (/ (if c (/ x 4) (/ x 2)) (one)) (expt 2 (* 2 h))))) :rule-classes nil
  :hints (("Goal" :cases ((equal e (- (* 2 h) 72)) (equal e (- (* 2 h) 71)))))))
(defthm rrad-is
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (not (zerp x f)))
           (and (integerp (rrad x f)) (<= (/ (one) 4) (rrad x f)) (< (rrad x f) (one)) (integerp (rhalf x f))
                (equal (* (nsig x f) (expt 2 (nexp x f))) (* (/ (rrad x f) (one)) (expt 2 (* 2 (rhalf x f)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rrad rhalf) (nsig nexp stdfmt prec floor mod))
           :use (norm-is (:instance half-of (e (+ 70 (nexp x f)))) (:instance rrad-alg (x (nsig x f)) (e (nexp x f)) (h (rhalf x f)) (c (= (mod (+ 70 (nexp x f)) 2) 0)))))))
(local (defthm exact-n (implies (and (posp n) (posp k) (<= n (expt 2 k)) (integerp i)) (exactp (* n (expt 2 i)) k)) :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= n (expt 2 k))) :in-theory (enable bvecp)
           :use ((:instance bvecp-exactp (x n) (n k)) (:instance exactp-shift (x n) (n k) (k i)) (:instance exactp-2**n (n (+ k i)) (m k)))))))
(local (defthm qs-between
  (implies (and (rationalp v) (< 0 v) (posp n) (posp k) (< n (expt 2 k)) (integerp i) (<= (* n (expt 2 i) n (expt 2 i)) v) (< v (* (1+ n) (expt 2 i) (1+ n) (expt 2 i))))
           (let ((a (qsqrt v (1+ k))))
             (and (<= (* n (expt 2 i)) a) (< a (* (1+ n) (expt 2 i))) (iff (= (* n (expt 2 i)) a) (= (* n (expt 2 i) n (expt 2 i)) v)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable qsqrt exactp)
           :use (exact-n (:instance exact-n (n (1+ n))) (:instance exactp-cmp-qsqrt (x v) (q (* n (expt 2 i))) (n (1+ k))) (:instance exactp-cmp-qsqrt (x v) (q (* (1+ n) (expt 2 i))) (n (1+ k))))))))
(local (defthm root-scale
  (implies (and (integerp x) (posp n) (integerp h) (natp j) (<= 2 j) (<= j 28))
           (let ((g (expt 2 (- 72 (* 2 j)))) (i (+ 2 (* -2 j) h)) (c (/ (expt 2 (* 2 h)) (* (one) (one)))))
             (and (rationalp c) (< 0 c) (equal (* (/ x (one)) (expt 2 (* 2 h))) (* (* x (one)) c))
                  (equal (* n (expt 2 i) n (expt 2 i)) (* (* n g n g) c)) (equal (* (1+ n) (expt 2 i) (1+ n) (expt 2 i)) (* (* (1+ n) g (1+ n) g) c)))))
  :rule-classes nil))
(local (defthm n-small-1 (implies (and (posp n) (natp j) (<= 2 j) (<= j 28) (< (* n (expt 2 (- 72 (* 2 j)))) (one))) (< n (expt 2 (- (* 2 j) 2)))) :rule-classes nil
  :hints (("Goal" :use ((:instance qv-1 (a n) (b (expt 2 (- (* 2 j) 2))) (c (expt 2 (- 72 (* 2 j))))))))))
(local (defthm lt-le-tr (implies (and (< a b) (<= b c)) (< a c)) :rule-classes nil))
(local (defthm ns-ints (implies (and (natp j) (integerp p) (<= j p)) (and (integerp (- (* 2 j) 2)) (integerp (1- (* 2 p))) (<= (- (* 2 j) 2) (1- (* 2 p))))) :rule-classes nil))
(local (defthm n-small (implies (and (posp n) (natp j) (<= 2 j) (<= j 28) (integerp p) (<= j p) (< (* n (expt 2 (- 72 (* 2 j)))) (one))) (< n (expt 2 (1- (* 2 p))))) :rule-classes nil
  :hints (("Goal" :in-theory (theory 'minimal-theory) :use (n-small-1 ns-ints (:instance expt-le (a (- (* 2 j) 2)) (b (1- (* 2 p)))) (:instance lt-le-tr (a n) (b (expt 2 (- (* 2 j) 2))) (c (expt 2 (1- (* 2 p))))))))))
(local (defthm rat-g (implies (and (posp n) (integerp j)) (and (rationalp (* n (expt 2 (- 72 (* 2 j))) n (expt 2 (- 72 (* 2 j))))) (rationalp (* (1+ n) (expt 2 (- 72 (* 2 j))) (1+ n) (expt 2 (- 72 (* 2 j))))))) :rule-classes nil))
(local (defthm pos-v (implies (and (integerp x) (< 0 x) (integerp e)) (and (rationalp (* (/ x (one)) (expt 2 e))) (< 0 (* (/ x (one)) (expt 2 e))))) :rule-classes nil))
(local (defthm qv-le (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c)) (and (iff (< (* a c) (* b c)) (< a b)) (iff (<= (* a c) (* b c)) (<= a b)) (iff (= (* a c) (* b c)) (= a b)))) :rule-classes nil))
(local (defthm rat-xo (implies (integerp x) (rationalp (* x (one)))) :rule-classes nil))
(local (defthm rc-ints (implies (and (integerp (prec f)) (integerp h) (natp j) (<= 2 j) (<= j (prec f))) (and (posp (1- (* 2 (prec f)))) (equal (1+ (1- (* 2 (prec f)))) (* 2 (prec f))) (integerp (+ 2 (* -2 j) h)) (equal (1- (* 2 j)) (- (* 2 j) 1)) (<= j j) (integerp j))) :rule-classes nil))
(local (defthm qs-rat (rationalp (qsqrt v n)) :rule-classes nil))
(local (defthm pos-from-4 (implies (and (integerp a) (<= (/ (one) 4) a)) (< 0 a)) :rule-classes nil))
(local (defthm one-times (implies (and (integerp a) (rationalp b)) (equal (* 1 a b) (* a b))) :rule-classes nil))
(local (defthm one-times-1 (implies (rationalp a) (equal (* 1 a) a)) :rule-classes nil))
(local (defthm j-int (implies (natp j) (integerp j)) :rule-classes nil))
(local (defthm j-int2 (implies (natp j) (and (integerp j) (equal (1- (* 2 j)) (- (* 2 j) 1)))) :rule-classes nil))
(local (defthm jj (<= j j) :rule-classes nil))
(local (defthm h2-int (implies (integerp h) (integerp (* 2 h))) :rule-classes nil))
(local (defthm pos-from-4x (implies (and (integerp x) (<= (/ (one) 4) x)) (< 0 x)) :rule-classes nil))
(local (defthm rc-abs (implies (and (rationalp a) (rationalp b) (rationalp d) (rationalp c) (< 0 c) (<= a b) (< b d) (iff (= a b) z)) (and (<= (* a c) (* b c)) (< (* b c) (* d c)) (iff (= (* a c) (* b c)) z))) :rule-classes nil
  :hints (("Goal" :in-theory (theory 'minimal-theory) :use (qv-le (:instance qv-le (a b) (b d)))))))
(local (defthm rc-1
  (implies (and (integerp x) (<= (/ (one) 4) x) (< x (one)) (integerp h) (natp j) (<= 2 j) (<= j 28) (root-inv j s q x))
           (let ((n (qint s q j)) (v (* (/ x (one)) (expt 2 (* 2 h)))) (i (+ 2 (* -2 j) h)))
             (and (<= (* n (expt 2 i) n (expt 2 i)) v) (< v (* (1+ n) (expt 2 i) (1+ n) (expt 2 i))) (iff (= (* n (expt 2 i) n (expt 2 i)) v) (= s 0)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp posp))
           :use (root-qint (:instance root-scale (n (qint s q j))) (:instance rat-g (n (qint s q j))) rat-xo
             (:instance rc-abs (a (* (qint s q j) (expt 2 (- 72 (* 2 j))) (qint s q j) (expt 2 (- 72 (* 2 j))))) (b (* x (one))) (d (* (1+ (qint s q j)) (expt 2 (- 72 (* 2 j))) (1+ (qint s q j)) (expt 2 (- 72 (* 2 j)))))
                (z (= s 0)) (c (/ (expt 2 (* 2 h)) (* (one) (one))))))))))
(local (defthm rc-2
  (implies (and (rationalp v) (< 0 v) (posp n) (natp j) (integerp i) (posp k) (equal kk (1+ k)) (< n (expt 2 k)) (<= (expt 2 (- (* 2 j) 3)) n) (integerp p) (or (= s 0) (<= (+ p 3) (* 2 j)))
                (<= (* n (expt 2 i) n (expt 2 i)) v) (< v (* (1+ n) (expt 2 i) (1+ n) (expt 2 i))) (iff (= (* n (expt 2 i) n (expt 2 i)) v) (= s 0)))
           (let ((a (qsqrt v kk)))
             (if (= (stk s) 0) (= a (* n (expt 2 i))) (and (<= p (expo n)) (< (* n (expt 2 i)) a) (< a (* (1+ n) (expt 2 i)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp posp))
           :cases ((= s 0)) :use (qs-between stk-bit sig-expo j-int)))))
(local (defthm root-close
  (implies (and (integerp x) (<= (/ (one) 4) x) (< x (one)) (integerp h) (natp j) (<= 2 j) (<= j 28) (root-inv j s q x)
                (stdfmt f) (<= j (prec f)) (or (= s 0) (<= (+ (prec f) 3) (* 2 j))))
           (let ((n (qint s q j)) (a (qsqrt (* (/ x (one)) (expt 2 (* 2 h))) (* 2 (prec f)))) (i (+ 2 (* -2 j) h)))
             (if (= (stk s) 0) (= a (* n (expt 2 i))) (and (<= (prec f) (expo n)) (< (* n (expt 2 i)) a) (< a (* (1+ n) (expt 2 i)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (root-qint prec-int rc-1 rc-ints pos-from-4x (:instance pos-v (e (* 2 h))) h2-int (:instance n-small (n (qint s q j)) (p (prec f)))
             (:instance rc-2 (v (* (/ x (one)) (expt 2 (* 2 h)))) (n (qint s q j)) (i (+ 2 (* -2 j) h)) (k (1- (* 2 (prec f)))) (kk (* 2 (prec f))) (p (prec f))))))))
(local (defthm root-n
  (implies (and (integerp x) (<= (/ (one) 4) x) (< x (one)) (natp j) (<= 2 j) (<= j 28) (root-inv j s q x))
           (and (posp (qint s q j)) (< (qint s q j) (expt 2 (- (* 2 j) 1)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (root-qint jj j-int2 (:instance n-small (n (qint s q j)) (p j)))))))
; Square root of a positive number
(defthm sqrt-a
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (natp md) (<= md 4) (not (zerp x f)) (= (sgnf x f) 0)
                (natp j) (<= 2 j) (<= j 28) (root-inv j s q (rrad x f)) (<= j (prec f)) (or (= s 0) (<= (+ (prec f) 3) (* 2 j))))
           (equal (rv-round (qsqrt (decode x f) (* 2 (prec f))) (rv-mode md) f)
                  (kround 0 (+ (* 2 (qint s q j)) (stk s)) (+ 1 (* -2 j) (rhalf x f)) md f 6)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(posp natp (:e bitp) (:e equal)))
           :use (norm-is rrad-is stk-bit (:instance pos-from-4 (a (rrad x f)))
             (:instance root-close (x (rrad x f)) (h (rhalf x f))) (:instance root-n (x (rrad x f))) (:instance qs-rat (v (* (/ (rrad x f) (one)) (expt 2 (* 2 (rhalf x f))))) (n (* 2 (prec f)))) (:instance e-arith (e (rhalf x f)))
             (:instance one-times (a (nsig x f)) (b (expt 2 (nexp x f)))) (:instance one-times-1 (a (qsqrt (* (/ (rrad x f) (one)) (expt 2 (* 2 (rhalf x f)))) (* 2 (prec f)))))
             (:instance close-round (s 0) (n (qint s q j)) (stk (stk s)) (j (+ 2 (* -2 j) (rhalf x f))) (a (qsqrt (* (/ (rrad x f) (one)) (expt 2 (* 2 (rhalf x f)))) (* 2 (prec f)))))
             (:instance to-kround (s 0) (n (qint s q j)) (stk (stk s)) (e (+ 1 (* -2 j) (rhalf x f))))))))
