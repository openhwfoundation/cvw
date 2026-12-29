; isum.lisp
;
; Purpose: Integer model of a sum of two scaled integers, proved to round like the exact sum
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "iround")
(encapsulate ()
(local (include-book "arithmetic-5/top" :dir :system))
(local (defthm expt-pos-int (implies (natp k) (and (integerp (expt 2 k)) (< 0 (expt 2 k)))) :rule-classes nil))
; pure arithmetic: q = expt 2 k as a positive integer
(local (defthm fl-interval-1
  (implies (and (integerp n) (rationalp y) (integerp q) (< 0 q) (integerp z)
                (< n (* y q)) (< (* y q) (1+ n)) (<= (* z q) n) (< n (* (1+ z) q)))
           (and (< z y) (< y (1+ z))))
  :rule-classes nil
  :hints (("Goal" :nonlinearp t
           :use ((:instance (:theorem (implies (and (integerp a) (integerp b) (< a b)) (<= (1+ a) b))) (a n) (b (* (1+ z) q)))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (<= b a)) (<= (* b c) (* a c)))) (a z) (b y) (c q))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (<= b a)) (<= (* b c) (* a c)))) (a y) (b (1+ z)) (c q)))))))
(local (defthm fl-interval-2
  (implies (and (integerp n) (integerp q) (< 0 q))
           (let ((z (fl (/ n q)))) (and (integerp z) (<= (* z q) n) (< n (* (1+ z) q)))))
  :rule-classes nil
  :hints (("Goal" :nonlinearp t :use ((:instance fl-def (x (/ n q))))))))
(local (defthm fl-between
  (implies (and (integerp z) (rationalp y) (< z y) (< y (1+ z))) (and (equal (fl y) z) (not (integerp y))))
  :rule-classes nil
  :hints (("Goal" :use ((:instance fl-unique (x y) (n z)))))))
(defthm fl-interval
  (implies (and (integerp n) (rationalp y) (integerp q) (< 0 q) (< n (* y q)) (< (* y q) (1+ n)))
           (and (equal (fl y) (fl (/ n q))) (not (integerp y))))
  :rule-classes nil
  :hints (("Goal" :in-theory (theory 'minimal-theory)
           :use (fl-interval-2 (:instance fl-interval-1 (z (fl (/ n q)))) (:instance fl-between (z (fl (/ n q))))))))

(local (defthm expo-interval
  (implies (and (posp n) (integerp j) (rationalp a) (< (* n (expt 2 j)) a) (< a (* (1+ n) (expt 2 j))))
           (equal (expo a) (+ (expo n) j)))
  :rule-classes nil
  :hints (("Goal" :nonlinearp t
           :use ((:instance expo-unique (x a) (n (+ (expo n) j)))
                 (:instance expo-lower-bound (x n)) (:instance expo-upper-bound (x n))
                 (:instance expt-pos-int (k (1+ (expo n))))
                 (:instance (:theorem (implies (and (integerp a) (integerp b) (< a b)) (<= (1+ a) b))) (a n) (b (expt 2 (1+ (expo n)))))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (<= b a)) (<= (* b c) (* a c)))) (a n) (b (expt 2 (expo n))) (c (expt 2 j)))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (<= b a)) (<= (* b c) (* a c)))) (a (expt 2 (1+ (expo n)))) (b (1+ n)) (c (expt 2 j))))))))

(defund y-of (a nn) (* a (expt 2 (- (- nn 2) (expo a)))))
(defthm fl-y-of
  (implies (and (posp n) (integerp j) (rationalp a) (< (* n (expt 2 j)) a) (< a (* (1+ n) (expt 2 j)))
                (integerp nn) (<= (- nn 2) (expo n)))
           (and (equal (fl (y-of a nn)) (fl (/ n (expt 2 (- (expo n) (- nn 2)))))) (not (integerp (y-of a nn)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable y-of)
           :use (expo-interval (:instance expt-pos-int (k (- (expo n) (- nn 2))))
                 (:instance fl-interval (y (y-of a nn)) (q (expt 2 (- (expo n) (- nn 2)))))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (< b a)) (< (* b c) (* a c)))) (a a) (b (* n (expt 2 j))) (c (expt 2 (- j))))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (< b a)) (< (* b c) (* a c)))) (b a) (a (* (1+ n) (expt 2 j))) (c (expt 2 (- j))))))))

(local (defthm rto-open
  (implies (and (rationalp a) (< 0 a) (integerp nn))
           (and (equal (exactp a (1- nn)) (integerp (y-of a nn)))
                (equal (rto a nn) (if (integerp (y-of a nn)) a
                                    (* (+ (fl (y-of a nn)) 1/2) (expt 2 (- (+ 2 (expo a)) nn)))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable rto rtz exactp sig sgn y-of)))))

(defthm rto-interval
  (implies (and (posp n) (integerp j) (integerp nn) (<= (- nn 2) (expo n))
                (rationalp a) (< (* n (expt 2 j)) a) (< a (* (1+ n) (expt 2 j)))
                (rationalp b) (< (* n (expt 2 j)) b) (< b (* (1+ n) (expt 2 j))))
           (and (equal (rto a nn) (rto b nn)) (equal (expo a) (expo b))
                (< 0 a) (< 0 b) (not (exactp a (1- nn))) (not (exactp b (1- nn)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable rto exactp)
           :use (fl-y-of (:instance fl-y-of (a b)) rto-open (:instance rto-open (a b)) expo-interval (:instance expo-interval (a b))))))
)
(local (include-book "arithmetic-5/top" :dir :system))
(local (defthm expt-mono
  (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))
  :rule-classes nil))
; Rounding cannot tell the two apart.
(local (defthm rnd-interval
  (implies (and (rationalp x) (rationalp y) (equal (rto x (+ 2 p)) (rto y (+ 2 p))) (common-mode-p mode) (posp p))
           (equal (rnd x mode p) (rnd y mode p)))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable rnd-rto rto rnd) :use ((:instance rnd-rto (m p) (n (+ 2 p))) (:instance rnd-rto (x y) (m p) (n (+ 2 p))))))))

(local (defthm drnd-interval
  (implies (and (rationalp x) (rationalp y) (equal (rto x (+ 2 (prec f))) (rto y (+ 2 (prec f)))) (common-mode-p mode)
                (formatp f) (posp (prec f)) (<= (abs x) (spn f)) (<= (abs y) (spn f)) (<= (expo x) (expo (spn f))) (<= (expo y) (expo (spn f))))
           (equal (drnd x mode f) (drnd y mode f)))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable drnd-rto rto drnd spn prec)
           :use ((:instance drnd-rto (n (+ 2 (prec f)))) (:instance drnd-rto (x y) (n (+ 2 (prec f)))))))))

(local (defthm rnd-inexact
  (implies (and (rationalp x) (not (exactp x (1+ p))) (posp p) (common-mode-p mode))
           (not (equal (rnd x mode p) x)))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable exactp rnd) :use ((:instance rnd-exactp-b (n p)) (:instance exactp-<= (m p) (n (1+ p))))))))

(local (defthm spn-facts
  (implies (stdfmt f) (and (formatp f) (posp (prec f)) (rationalp (spn f)) (equal (spn f) (expt 2 (- 1 (bias f)))) (integerp (bias f))
                           (equal (expo (spn f)) (- 1 (bias f))) (exactp (spn f) (1+ (prec f)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable stdfmt hp sp dp spn bias prec expw formatp explicitp sigw exactp sig)))))

(local (defthm exactp-minus-x (equal (exactp (- x) n) (exactp x n)) :rule-classes nil
  :hints (("Goal" :in-theory (enable exactp sig)))))

(local (defthm drnd-inexact
  (implies (and (rationalp x) (not (= x 0)) (not (exactp x (1+ (prec f)))) (stdfmt f) (<= (abs x) (spn f)) (common-mode-p mode))
           (not (equal (drnd x mode f) x)))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (drepp sgn) (exactp drnd spn prec bias stdfmt))
           :use (spn-facts drnd-exactp-a (:instance exactp-minus-x (n (1+ (prec f))))
                 (:instance exactp-<= (m (+ (1- (prec f)) (bias f) (expo x))) (n (1+ (prec f)))))))))

(local (defthm small-by-expo
  (implies (and (stdfmt f) (rationalp x) (not (= x 0)))
           (and (equal (< (abs x) (spn f)) (< (expo x) (- 1 (bias f))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable spn prec bias stdfmt) :cases ((< (expo x) (- 1 (bias f)))))
          ("Subgoal 2" :use (spn-facts expo-lower-bound (:instance expt-mono (a (- 1 (bias f))) (b (expo x)))))
          ("Subgoal 1" :use (spn-facts expo-upper-bound (:instance expt-mono (b (- 1 (bias f))) (a (1+ (expo x)))))))))

(local (defthm rnd-not-tiny
  (implies (and (stdfmt f) (common-mode-p mode) (rationalp x) (<= (spn f) (abs x)))
           (<= (spn f) (abs (rnd x mode (prec f)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable spn prec bias stdfmt exactp rnd)
           :use (spn-facts (:instance exactp-minus-x (x (spn f)) (n (prec f)))
                 (:instance (:theorem (implies (and (integerp p) (integerp b) (< 0 p)) (exactp (expt 2 b) p))) (p (prec f)) (b (- 1 (bias f))))
                 (:instance rnd-exactp-b (x (spn f)) (n (prec f))) (:instance rnd-exactp-b (x (- (spn f))) (n (prec f)))
                 (:instance rnd-monotone (x (spn f)) (y x) (n (prec f))) (:instance rnd-monotone (x x) (y (- (spn f))) (n (prec f)))))
          ("Subgoal 1" :in-theory (enable exactp sig)))))

(local (defthm rv-round-cong
  (implies (and (stdfmt f) (common-mode-p mode) (rationalp x) (rationalp y) (not (= x 0)) (not (= y 0))
                (equal (< x 0) (< y 0))
                (equal (expo x) (expo y))
                (equal (rto x (+ 2 (prec f))) (rto y (+ 2 (prec f))))
                (not (exactp x (1+ (prec f)))) (not (exactp y (1+ (prec f)))))
           (equal (rv-round x mode f) (rv-round y mode f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rv-round sgn) (exactp drnd rnd spn lpn prec bias stdfmt rto iencode nencode dencode zencode abs))
           :use (spn-facts rnd-not-tiny (:instance rnd-not-tiny (x y)) small-by-expo (:instance small-by-expo (x y)) (:instance rnd-interval (p (prec f))) drnd-interval
                 (:instance rnd-inexact (p (prec f))) (:instance rnd-inexact (x y) (p (prec f))) drnd-inexact (:instance drnd-inexact (x y)))))))

(defthm rv-round-interval
  (implies (and (stdfmt f) (common-mode-p mode) (posp n) (integerp j) (<= (prec f) (expo n)) (bitp s)
                (rationalp a) (< (* n (expt 2 j)) a) (< a (* (1+ n) (expt 2 j)))
                (rationalp b) (< (* n (expt 2 j)) b) (< b (* (1+ n) (expt 2 j))))
           (equal (rv-round (* (if (= s 1) -1 1) a) mode f) (rv-round (* (if (= s 1) -1 1) b) mode f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable exactp prec bias stdfmt rto)
           :use (spn-facts (:instance rto-interval (nn (+ 2 (prec f)))) (:instance rv-round-cong (x a) (y b)) (:instance rv-round-cong (x (- a)) (y (- b)))
                 (:instance exactp-minus-x (x a) (n (1+ (prec f)))) (:instance exactp-minus-x (x b) (n (1+ (prec f))))
                 (:instance expo-minus (x a)) (:instance expo-minus (x b)) (:instance rto-minus (x a) (n (+ 2 (prec f)))) (:instance rto-minus (x b) (n (+ 2 (prec f))))))))
; Sum of (-1)^sx mx 2^ex and (-1)^sy my 2^ey, not both zero, as sign, magnitude and exponent.
; If the exponents are more than lim apart, the small operand becomes a sticky one.
; k is the number of bits that the large operand is shifted in that case.
(defund isum1 (sx mx ex sy my ey k lim)
  (if (< lim (- ex ey))
      (mv sx (if (= sx sy) (1+ (* 2 (ash mx k))) (1- (* 2 (ash mx k)))) (- ex (1+ k)))
    (let ((xx (ash mx (- ex ey))))
      (cond ((= sx sy) (mv sx (+ xx my) ey))
            ((< xx my) (mv sy (- my xx) ey))
            (t (mv sx (- xx my) ey))))))
(defund isum (sx mx ex sy my ey k lim)
  (cond ((= mx 0) (mv sy my ey))
        ((= my 0) (mv sx mx ex))
        ((< ex ey) (isum1 sy my ey sx mx ex k lim))
        (t (isum1 sx mx ex sy my ey k lim))))
(defund ival (s m e) (* (if (= s 1) -1 1) m (expt 2 e)))

(local (defthm ival-0 (implies (and (integerp m) (integerp e)) (and (rationalp (ival s m e)) (equal (= (ival s m e) 0) (= m 0)))) :rule-classes nil :hints (("Goal" :in-theory (enable ival)))))
(local (defthm iround-ival (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f)) (equal (iround s m e mode f) (rv-round (ival s m e) mode f)))
  :rule-classes nil :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(ival)) :use iround-is-rv-round))))
(local (defthm ash-exact (implies (and (integerp m) (natp k)) (equal (ash m k) (* m (expt 2 k)))) :hints (("Goal" :in-theory (enable ash)))))

(local (defthm isum1-exact
  (implies (and (natp mx) (natp my) (bitp sx) (bitp sy) (integerp ex) (integerp ey) (<= ey ex) (<= (- ex ey) lim))
           (mv-let (s m e) (isum1 sx mx ex sy my ey k lim)
             (and (equal (ival s m e) (+ (ival sx mx ex) (ival sy my ey))) (natp m) (bitp s) (integerp e))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable isum1 ival)))))

(local (defthm tiny-term
  (implies (and (posp my) (integerp ex) (integerp ey) (natp w) (natp k) (< my (expt 2 w)) (< (+ w k) (- ex ey)))
           (and (< 0 (* my (expt 2 ey))) (< (* my (expt 2 ey)) (expt 2 (- ex k)))))
  :rule-classes nil
  :hints (("Goal" :nonlinearp t :use ((:instance expt-mono (a (+ w ey)) (b (- ex k)))
           (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (< b a)) (< (* b c) (* a c)))) (a (expt 2 w)) (b my) (c (expt 2 ey))))))))

(local (defthm mult-le (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (<= b a)) (<= (* b c) (* a c))) :rule-classes nil))
(local (defthm tiny-less
  (implies (and (posp my) (posp mx) (integerp ex) (integerp ey) (natp w) (natp k) (< my (expt 2 w)) (< (+ w k) (- ex ey)))
           (< (* my (expt 2 ey)) (* mx (expt 2 ex))))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(posp natp (:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-positive-base) (:type-prescription acl2::expt-type-prescription-rationalp-base) unicity-of-1 fix commutativity-of-+))
           :use (tiny-term (:instance expt-mono (a (- ex k)) (b ex))
           (:instance mult-le (a mx) (b 1) (c (expt 2 ex))))))))

(local (defthm expo-big
  (implies (and (posp mx) (natp p) (integerp k) (< p k))
           (and (<= p (expo (* mx (expt 2 k)))) (<= p (expo (1- (* mx (expt 2 k))))) (posp (* mx (expt 2 k))) (posp (1- (* mx (expt 2 k)))) (< 1 (* mx (expt 2 (1+ k))))))
  :rule-classes nil
  :hints (("Goal" :nonlinearp t :use ((:instance expo>= (x (* mx (expt 2 k))) (n p)) (:instance expo>= (x (1- (* mx (expt 2 k)))) (n p))
           (:instance expt-mono (a (1+ p)) (b k)) (:instance expt-mono (a 0) (b p)))))))

(local (defthm sticky-plus
  (implies (and (stdfmt f) (common-mode-p mode) (posp n) (integerp j) (<= (prec f) (expo n)) (bitp s) (rationalp b) (< 0 b) (< b (expt 2 j)))
           (equal (rv-round (* (if (= s 1) -1 1) (+ (* n (expt 2 j)) b)) mode f)
                  (rv-round (* (if (= s 1) -1 1) (+ (* n (expt 2 j)) (expt 2 (1- j)))) mode f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable prec bias stdfmt)
           :use ((:instance rv-round-interval (a (+ (* n (expt 2 j)) b)) (b (+ (* n (expt 2 j)) (expt 2 (1- j))))))))))
(local (defthm sticky-minus
  (implies (and (stdfmt f) (common-mode-p mode) (posp (1- n)) (integerp j) (<= (prec f) (expo (1- n))) (bitp s) (rationalp b) (< 0 b) (< b (expt 2 j)))
           (equal (rv-round (* (if (= s 1) -1 1) (- (* n (expt 2 j)) b)) mode f)
                  (rv-round (* (if (= s 1) -1 1) (- (* n (expt 2 j)) (expt 2 (1- j)))) mode f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable prec bias stdfmt)
           :use ((:instance rv-round-interval (n (1- n)) (a (- (* n (expt 2 j)) b)) (b (- (* n (expt 2 j)) (expt 2 (1- j))))))))))

(local (defthm isum1-sticky
  (implies (and (stdfmt f) (common-mode-p mode) (posp mx) (posp my) (bitp sx) (bitp sy) (integerp ex) (integerp ey)
                (natp w) (< my (expt 2 w)) (integerp k) (< (prec f) k) (integerp lim) (<= (+ w k) lim) (< lim (- ex ey)))
           (mv-let (s m e) (isum1 sx mx ex sy my ey k lim)
             (and (equal (rv-round (ival s m e) mode f) (rv-round (+ (ival sx mx ex) (ival sy my ey)) mode f))
                  (posp m) (bitp s) (integerp e) (not (= (+ (ival sx mx ex) (ival sy my ey)) 0)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= sx sy)) :in-theory (e/d (isum1 ival) (prec bias stdfmt)))
          ("Subgoal 1" :use (spn-facts tiny-term tiny-less (:instance expo-big (p (prec f)))
             (:instance sticky-plus (s sx) (n (* mx (expt 2 k))) (j (- ex k)) (b (* my (expt 2 ey))))))
          ("Subgoal 2" :use (spn-facts tiny-term tiny-less (:instance expo-big (p (prec f)))
             (:instance sticky-minus (s sx) (n (* mx (expt 2 k))) (j (- ex k)) (b (* my (expt 2 ey)))))))))

; Rounding the model's sum gives the specified rounding of the exact sum.
(defthm isum-thm
  (implies (and (stdfmt f) (common-mode-p mode) (natp mx) (natp my) (bitp sx) (bitp sy) (integerp ex) (integerp ey)
                (natp w) (< mx (expt 2 w)) (< my (expt 2 w)) (integerp k) (< (prec f) k) (integerp lim) (<= (+ w k) lim)
                (not (and (= mx 0) (= my 0))))
           (mv-let (s m e) (isum sx mx ex sy my ey k lim)
             (let ((u (+ (ival sx mx ex) (ival sy my ey))))
               (and (equal (= m 0) (= u 0)) (natp m) (bitp s) (integerp e)
                    (implies (not (= m 0)) (equal (iround s m e mode f) (rv-round u mode f)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (isum) (iround prec bias stdfmt ival))
           :use (spn-facts isum1-exact isum1-sticky (:instance isum1-exact (sx sy) (mx my) (ex ey) (sy sx) (my mx) (ey ex))
                 (:instance isum1-sticky (sx sy) (mx my) (ex ey) (sy sx) (my mx) (ey ex))
                 (:instance ival-0 (s sx) (m mx) (e ex)) (:instance ival-0 (s sy) (m my) (e ey))
                 (:instance iround-ival (s (mv-nth 0 (isum sx mx ex sy my ey k lim))) (m (mv-nth 1 (isum sx mx ex sy my ey k lim))) (e (mv-nth 2 (isum sx mx ex sy my ey k lim))))
                 (:instance ival-0 (s (mv-nth 0 (isum sx mx ex sy my ey k lim))) (m (mv-nth 1 (isum sx mx ex sy my ey k lim))) (e (mv-nth 2 (isum sx mx ex sy my ey k lim))))))))
