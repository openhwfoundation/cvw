; order.lisp
;
; Purpose: Codes ordered like numbers: models of compare and min/max, proved equal to the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "iround")
(local (include-book "arithmetic-5/top" :dir :system))
; A finite number as an integer significand and an exponent.
(defund isig (x f) (if (= (expf x f) 0) (manf x f) (+ (expt 2 (1- (prec f))) (manf x f))))
(defund iex (x f) (- (if (= (expf x f) 0) 1 (expf x f)) (+ (bias f) (1- (prec f)))))
; Codes ordered like the numbers they stand for
(defund ikey (x f) (if (= (sgnf x f) 1) (- (bits x (- (width f) 2) 0)) (bits x (- (width f) 2) 0)))
(defund finp (x f) (not (or (nanp x f) (infp x f))))

(local (defthm fmt-width (implies (stdfmt f) (and (formatp f) (not (explicitp f)) (integerp (prec f)) (< 1 (prec f)) (integerp (expw f)) (< 1 (expw f)) (equal (prec f) (1+ (sigw f))) (integerp (sigw f)) (< 0 (sigw f)) (equal (width f) (+ (expw f) (prec f)))
                 (integerp (bias f)) (< 0 (bias f)) (equal (bias f) (1- (expt 2 (1- (expw f)))))))
  :rule-classes nil :hints (("Goal" :in-theory (enable stdfmt width prec sigw expw bias formatp explicitp hp sp dp)))))

(local (defthm fields
  (implies (stdfmt f)
           (and (integerp (expf x f)) (<= 0 (expf x f)) (< (expf x f) (expt 2 (expw f)))
                (integerp (manf x f)) (<= 0 (manf x f)) (< (manf x f) (expt 2 (1- (prec f))))
                (bitp (sgnf x f)) (equal (sigf x f) (manf x f))
                (equal (bits x (- (width f) 2) 0) (+ (* (expt 2 (1- (prec f))) (expf x f)) (manf x f)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (expf manf sgnf sigf bvecp) (prec bias expw sigw stdfmt width bits-bvecp))
           :use (fmt-width (:instance bits-bounds (i (+ (expw f) (sigw f) -1)) (j (sigw f)))
                 (:instance bits-bounds (i (1- (sigw f))) (j 0))
                 (:instance bits-plus-bits (n (+ (expw f) (sigw f) -1)) (p (sigw f)) (m 0))
                 (:instance bitn-0-1 (n (+ (expw f) (sigw f)))))))))

(defthm decode-is-ival
  (implies (stdfmt f)
           (equal (decode x f) (* (if (= (sgnf x f) 1) -1 1) (isig x f) (expt 2 (iex x f)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (isig iex decode ndecode ddecode) (stdfmt width prec bias expw sigw)) :use (fmt-width fields))))
; The order of codes is the order of numbers.
(local (defthm expt-mono
  (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b))) :rule-classes nil))
(local (defthm mult-le (implies (and (rationalp a) (rationalp b) (rationalp c) (<= 0 c) (<= b a)) (<= (* b c) (* a c))) :rule-classes nil))
(local (defthm mult-lt (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (< b a)) (< (* b c) (* a c))) :rule-classes nil))
(local (defthm order-1a (implies (and (integerp e1) (integerp e2) (< e1 e2)) (<= (* 2 (expt 2 e1)) (expt 2 e2))) :rule-classes nil
  :hints (("Goal" :use ((:instance expt-mono (a (1+ e1)) (b e2)))))))
(local (defthm order-1b (implies (and (integerp e1) (integerp e2) (posp h) (natp m1) (natp m2) (< m1 (* 2 h)) (<= h m2) (< e1 e2)) (< (+ (* e1 h) m1) (+ (* e2 h) m2))) :rule-classes nil
  :hints (("Goal" :nonlinearp t :use ((:instance mult-le (a e2) (b (1+ e1)) (c h)))))))
(local (defthm order-1
  (implies (and (natp m1) (natp m2) (integerp e1) (integerp e2) (posp h) (< m1 (* 2 h)) (<= h m2) (< e1 e2))
           (and (< (* m1 (expt 2 e1)) (* m2 (expt 2 e2))) (< (+ (* e1 h) m1) (+ (* e2 h) m2))))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(natp posp acl2::|(* y x)| acl2::|(* y (* x z))| acl2::|(* (* x y) z)| (:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-positive-base) (:type-prescription acl2::expt-type-prescription-rationalp-base)))
           :use (order-1a order-1b (:instance mult-lt (a (* 2 h)) (b m1) (c (expt 2 e1)))
                 (:instance mult-le (a m2) (b h) (c (expt 2 e2))) (:instance mult-le (a (expt 2 e2)) (b (* 2 (expt 2 e1))) (c h)))))))

(local (defthm order-eq
  (implies (and (natp m1) (natp m2) (integerp e))
           (and (equal (< (* m1 (expt 2 e)) (* m2 (expt 2 e))) (< m1 m2)) (equal (equal (* m1 (expt 2 e)) (* m2 (expt 2 e))) (equal m1 m2))))
  :rule-classes nil))
(local (defthm order-sum
  (implies (and (natp m1) (natp m2) (integerp e) (posp h))
           (and (equal (< (+ (* e h) m1) (+ (* e h) m2)) (< m1 m2)) (equal (equal (+ (* e h) m1) (+ (* e h) m2)) (equal m1 m2))))
  :rule-classes nil))
(local (defthm order-mag
  (implies (and (natp m1) (natp m2) (integerp e1) (integerp e2) (posp h) (< m1 (* 2 h)) (< m2 (* 2 h))
                (or (<= h m1) (<= e1 e2)) (or (<= h m2) (<= e2 e1)))
           (and (equal (< (* m1 (expt 2 e1)) (* m2 (expt 2 e2))) (< (+ (* e1 h) m1) (+ (* e2 h) m2)))
                (equal (equal (* m1 (expt 2 e1)) (* m2 (expt 2 e2))) (equal (+ (* e1 h) m1) (+ (* e2 h) m2)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((< e1 e2) (< e2 e1) (equal e1 e2)) :in-theory (union-theories (theory 'minimal-theory) '(natp posp))
           :use (order-1 (:instance order-1 (m1 m2) (m2 m1) (e1 e2) (e2 e1)) (:instance order-eq (e e1)) (:instance order-sum (e e1)))))))

(local (defthm small-more-1 (implies (integerp p) (and (integerp (1- p)) (<= (1- p) p))) :rule-classes nil))
(local (defthm expt-dbl (implies (integerp p) (equal (expt 2 p) (+ (expt 2 (1- p)) (expt 2 (1- p))))) :rule-classes nil))
(local (defthm small-more (implies (and (rationalp x) (integerp p) (< x (expt 2 (1- p)))) (and (< x (expt 2 p)) (< (+ x (expt 2 (1- p))) (expt 2 p)))) :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-rationalp-base) (:type-prescription acl2::expt-type-prescription-positive-base)))
     :use (small-more-1 expt-dbl (:instance expt-mono (a (1- p)) (b p)))))))
(local (defthm mag-is
  (implies (stdfmt f)
           (and (natp (isig x f)) (< (isig x f) (* 2 (expt 2 (1- (prec f))))) (integerp (iex x f)) (posp (expt 2 (1- (prec f))))
                (or (<= (expt 2 (1- (prec f))) (isig x f)) (= (iex x f) (- 1 (+ (bias f) (1- (prec f))))))
                (<= (- 1 (+ (bias f) (1- (prec f)))) (iex x f))
                (natp (bits x (- (width f) 2) 0)) (bitp (sgnf x f)) (integerp (* (- 1 (+ (bias f) (1- (prec f)))) (expt 2 (1- (prec f))))) (equal (= (isig x f) 0) (= (bits x (- (width f) 2) 0) 0))
                (equal (+ (* (iex x f) (expt 2 (1- (prec f)))) (isig x f))
                       (+ (bits x (- (width f) 2) 0) (* (- 1 (+ (bias f) (1- (prec f)))) (expt 2 (1- (prec f))))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (isig iex) (stdfmt width prec bias expw sigw)) :use (fmt-width fields (:instance small-more (x (manf x f)) (p (prec f))))))))

(local (defthm sign-order
  (implies (and (rationalp vx) (rationalp vy) (<= 0 vx) (<= 0 vy) (natp kx) (natp ky) (bitp sx) (bitp sy)
                (equal (< vx vy) (< kx ky)) (equal (equal vx vy) (equal kx ky)) (equal (= vx 0) (= kx 0)) (equal (= vy 0) (= ky 0)))
           (and (equal (< (* (if (= sx 1) -1 1) vx) (* (if (= sy 1) -1 1) vy)) (< (if (= sx 1) (- kx) kx) (if (= sy 1) (- ky) ky)))
                (equal (equal (* (if (= sx 1) -1 1) vx) (* (if (= sy 1) -1 1) vy)) (equal (if (= sx 1) (- kx) kx) (if (= sy 1) (- ky) ky)))))
  :rule-classes nil))
(local (defthm val-0 (implies (and (natp m) (integerp e)) (and (rationalp (* m (expt 2 e))) (<= 0 (* m (expt 2 e))) (equal (= (* m (expt 2 e)) 0) (= m 0)))) :rule-classes nil))
(local (defthm shift-order (implies (and (integerp k1) (integerp k2) (integerp c) (equal a1 (+ k1 c)) (equal a2 (+ k2 c)))
   (and (equal (< a1 a2) (< k1 k2)) (equal (equal a1 a2) (equal k1 k2)))) :rule-classes nil))
(local (defthm base-e (implies (and (<= b e1) (or (<= h m2) (= e2 b))) (or (<= h m2) (<= e2 e1))) :rule-classes nil))
(local (defthm key-abs
  (implies (and (natp m1) (natp m2) (integerp e1) (integerp e2) (posp h) (< m1 (* 2 h)) (< m2 (* 2 h))
                (<= b e1) (<= b e2) (or (<= h m1) (= e1 b)) (or (<= h m2) (= e2 b))
                (integerp k1) (integerp k2) (integerp c)
                (equal (+ (* e1 h) m1) (+ k1 c)) (equal (+ (* e2 h) m2) (+ k2 c)))
           (and (equal (< (* m1 (expt 2 e1)) (* m2 (expt 2 e2))) (< k1 k2))
                (equal (equal (* m1 (expt 2 e1)) (* m2 (expt 2 e2))) (equal k1 k2))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (order-mag base-e (:instance base-e (e1 e2) (e2 e1) (m2 m1))
                 (:instance shift-order (a1 (+ (* e1 h) m1)) (a2 (+ (* e2 h) m2))))))))
(local (defthm key-order
  (implies (stdfmt f)
           (let ((kx (bits x (- (width f) 2) 0)) (ky (bits y (- (width f) 2) 0)))
             (and (equal (< (* (isig x f) (expt 2 (iex x f))) (* (isig y f) (expt 2 (iex y f)))) (< kx ky))
                  (equal (equal (* (isig x f) (expt 2 (iex x f))) (* (isig y f) (expt 2 (iex y f)))) (equal kx ky)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription bits-nonnegative-integerp-type) natp))
           :use (mag-is (:instance mag-is (x y))
                 (:instance key-abs (m1 (isig x f)) (e1 (iex x f)) (m2 (isig y f)) (e2 (iex y f)) (h (expt 2 (1- (prec f))))
                   (b (- 1 (+ (bias f) (1- (prec f))))) (k1 (bits x (- (width f) 2) 0)) (k2 (bits y (- (width f) 2) 0))
                   (c (* (- 1 (+ (bias f) (1- (prec f)))) (expt 2 (1- (prec f)))))))))))
(defthm order-is
  (implies (stdfmt f)
           (and (equal (< (decode x f) (decode y f)) (< (ikey x f) (ikey y f)))
                (equal (equal (decode x f) (decode y f)) (equal (ikey x f) (ikey y f)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(ikey))
           :use (decode-is-ival (:instance decode-is-ival (x y)) mag-is (:instance mag-is (x y)) key-order
                 (:instance val-0 (m (isig x f)) (e (iex x f))) (:instance val-0 (m (isig y f)) (e (iex y f)))
                 (:instance sign-order (sx (sgnf x f)) (sy (sgnf y f)) (vx (* (isig x f) (expt 2 (iex x f)))) (vy (* (isig y f) (expt 2 (iex y f))))
                   (kx (bits x (- (width f) 2) 0)) (ky (bits y (- (width f) 2) 0)))))))

(defund codep (x f) (and (natp x) (< x (expt 2 (width f)))))
(local (defthm codep-enc (implies (stdfmt f) (and (equal (encodingp x f) (and (stdfmt f) (bvecp x (width f)))) (equal (codep x f) (bvecp x (width f))))) :rule-classes nil
  :hints (("Goal" :in-theory (e/d (stdfmt encodingp codep width bvecp) (prec sigw expw)) :use fmt-width))))

(local (defthm inf-arith-1
  (implies (and (natp e) (natp k) (posp h) (natp m) (< m h)) (< (+ (* h e) m) (* (+ 1 e k) h)))
  :rule-classes nil))
(local (defthm inf-arith
  (implies (and (natp e) (integerp w) (posp h) (natp m) (< m h) (< e w))
           (and (<= (+ (* h e) m) (+ (* (1- w) h) (if (= e (1- w)) m 0)))
                (equal (equal (+ (* h e) m) (* (1- w) h)) (and (= e (1- w)) (= m 0)))
                (implies (= m 0) (<= (+ (* h e) m) (* (1- w) h)))))
  :rule-classes nil
  :hints (("Goal" :cases ((= e (1- w)) (<= e (- w 2)))) ("Subgoal 1" :use ((:instance inf-arith-1 (k (- w (+ 2 e)))))))))
(local (defthm pos-prod (implies (and (posp h) (integerp w) (< 1 w)) (posp (* (1- w) h))) :rule-classes nil))
(local (defthm inf-key
  (implies (and (stdfmt f) (codep x f) (not (nanp x f)))
           (let ((im (* (1- (expt 2 (expw f))) (expt 2 (1- (prec f))))) (mag (bits x (- (width f) 2) 0)))
             (and (<= mag im) (posp im) (equal (infp x f) (equal mag im)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (nanp infp unsupp) (stdfmt width prec bias expw sigw bvecp encodingp))
           :use (codep-enc fmt-width fields mag-is (:instance pos-prod (h (expt 2 (1- (prec f)))) (w (expt 2 (expw f)))) (:instance expt-mono (a 1) (b (expw f)))
                 (:instance inf-arith (h (expt 2 (1- (prec f)))) (w (expt 2 (expw f))) (e (expf x f)) (m (manf x f))))))))

(local (defthm code-split
  (implies (and (stdfmt f) (codep x f))
           (equal x (+ (* (sgnf x f) (expt 2 (1- (width f)))) (bits x (- (width f) 2) 0))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (sgnf) (stdfmt width prec bias expw sigw bits-tail bvecp))
           :use (codep-enc fmt-width (:instance bits-tail (i (1- (width f)))) (:instance bitn-plus-bits (n (1- (width f))) (m 0)))))))

(defthm rv-lt-is
  (implies (and (stdfmt f) (codep x f) (codep y f) (not (nanp x f)) (not (nanp y f)))
           (equal (rv-lt x y f) (< (ikey x f) (ikey y f))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (ikey rv-lt) (stdfmt width prec bias expw sigw decode bvecp codep))
           :use (order-is inf-key (:instance inf-key (x y)) mag-is (:instance mag-is (x y))))))
(defthm rv-eq-is
  (implies (and (stdfmt f) (codep x f) (codep y f) (not (nanp x f)) (not (nanp y f)))
           (equal (rv-eq x y f) (= (ikey x f) (ikey y f))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (ikey rv-eq) (stdfmt width prec bias expw sigw decode bvecp codep))
           :use (order-is inf-key (:instance inf-key (x y)) mag-is (:instance mag-is (x y)) code-split (:instance code-split (x y))))))

; Models of compare and min/max that need no exact arithmetic
(defund i-feq (x y f)
  (if (or (nanp x f) (nanp y f))
      (mv 0 (if (or (snanp x f) (snanp y f)) 16 0))
    (mv (if (= (ikey x f) (ikey y f)) 1 0) 0)))
(defund i-flt (x y or-eq quiet f)
  (if (or (nanp x f) (nanp y f))
      (mv 0 (if (and quiet (not (snanp x f)) (not (snanp y f))) 0 16))
    (mv (if (or (< (ikey x f) (ikey y f)) (and or-eq (= (ikey x f) (ikey y f)))) 1 0) 0)))
(defund i-minmax (x y max prop f)
  (let ((nv (if (or (snanp x f) (snanp y f)) 16 0)))
    (cond ((and (nanp x f) (or prop (nanp y f))) (mv (qnan f) nv))
          ((nanp x f) (mv y nv))
          ((nanp y f) (mv (if prop (qnan f) x) nv))
          (t (let ((x-less (or (< (ikey x f) (ikey y f))
                               (and (= (ikey x f) (ikey y f)) (= (sgnf x f) 1)))))
               (mv (if x-less (if max y x) (if max x y)) nv))))))
(defthmd rv-feq-is (implies (and (stdfmt f) (codep x f) (codep y f)) (equal (rv-feq x y f) (i-feq x y f)))
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(rv-feq i-feq)) :use rv-eq-is)))
(defthmd rv-flt-is (implies (and (stdfmt f) (codep x f) (codep y f)) (equal (rv-flt x y or-eq quiet f) (i-flt x y or-eq quiet f)))
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(rv-flt i-flt)) :use (rv-eq-is rv-lt-is))))
(defthmd rv-minmax-is (implies (and (stdfmt f) (codep x f) (codep y f)) (equal (rv-minmax x y max prop f) (i-minmax x y max prop f)))
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(rv-minmax i-minmax)) :use (rv-eq-is rv-lt-is))))
(local (defthm expt-dbl2 (implies (integerp (prec f)) (equal (* 2 (expt 2 (1- (prec f)))) (expt 2 (prec f)))) :rule-classes nil))
(defthm mag-facts
  (implies (stdfmt f)
           (and (natp (isig x f)) (< (isig x f) (expt 2 (prec f))) (integerp (iex x f)) (bitp (sgnf x f)) (integerp (prec f)) (< 1 (prec f))
                (integerp (expf x f)) (<= 0 (expf x f)) (integerp (manf x f)) (<= 0 (manf x f)) (posp (expt 2 (1- (prec f)))) (equal (sigf x f) (manf x f))
                (implies (codep x f) (and (formatp f) (encodingp x f)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable stdfmt prec bias expw sigw width isig iex) :use (mag-is fields fmt-width codep-enc expt-dbl2))))
