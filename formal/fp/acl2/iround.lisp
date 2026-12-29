; iround.lisp
;
; Purpose: Proof that the integer rounder iround equals the rational specification rv-round
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "iround-base")
(local (include-book "arithmetic-5/top" :dir :system))

(defund stdfmt (f) (and (formatp f) (not (explicitp f))))

(local (defthm fmt-facts
  (implies (stdfmt f)
           (and (formatp f) (not (explicitp f)) (integerp (prec f)) (< 1 (prec f))
                (integerp (expw f)) (< 1 (expw f)) (equal (sigw f) (1- (prec f)))
                (integerp (bias f)) (< 0 (bias f))
                (equal (bias f) (1- (expt 2 (1- (expw f)))))))
  :hints (("Goal" :in-theory (enable stdfmt formatp prec expw explicitp sigw bias)))
  :rule-classes nil))

(local (defthm cat3
  (implies (and (bitp s) (natp a) (natp b) (posp w) (posp n) (< a (expt 2 w)) (< b (expt 2 n)))
           (equal (cat s 1 a w b n)
                  (+ (* s (expt 2 (+ w n))) (* a (expt 2 n)) b)))
  :hints (("Goal" :in-theory (enable binary-cat bvecp)
           :use ((:instance bits-tail (x a) (i (1- w))) (:instance bits-tail (x b) (i (1- n)))
                 (:instance cat-bvecp (x a) (m w) (y b) (n n) (k (+ w n))))))))

(local (defthm cat3-mod
  (implies (and (bitp s) (natp a) (integerp b) (posp w) (posp n) (< a (expt 2 w)))
           (equal (cat s 1 a w b n)
                  (+ (* s (expt 2 (+ w n))) (* a (expt 2 n)) (bits b (1- n) 0))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable binary-cat) :use ((:instance cat3 (b (bits b (1- n) 0))) (:instance bits-bounds (x b) (i (1- n)) (j 0)))))))

(local (defthm sig-scaled
  (implies (and (posp r) (integerp e))
           (and (equal (* (sig (* r (expt 2 e))) (expt 2 (+ (expo (* r (expt 2 e))) (- e)))) r)
                (equal (sig (- (* r (expt 2 e)))) (sig (* r (expt 2 e))))
                (equal (expo (- (* r (expt 2 e)))) (expo (* r (expt 2 e))))
                (equal (sgn (* r (expt 2 e))) 1)
                (equal (sgn (- (* r (expt 2 e)))) -1)))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable sig sgn) :use ((:instance expo-minus (x (* r (expt 2 e)))))))))

(local (defthm bits-drop-top
  (implies (and (integerp r) (integerp n) (< 0 n) (<= (expt 2 n) r) (< r (expt 2 (1+ n))))
           (equal (bits r (1- n) 0) (- r (expt 2 n))))
  :hints (("Goal" :use ((:instance bits-mod (x r) (i (1- n)))
                        (:instance mod-force (m r) (n (expt 2 n)) (a 1)))))))

(local (defthm expo-scaled
  (implies (and (integerp r) (integerp p) (< 0 p) (integerp q) (<= (expt 2 (1- p)) r) (< r (expt 2 p)))
           (and (equal (expo (* r (expt 2 q))) (+ q p -1))
                (equal (* (sig (* r (expt 2 q))) (expt 2 (1- p))) r)
                (equal (expo (- (* r (expt 2 q)))) (+ q p -1))
                (equal (* (sig (- (* r (expt 2 q)))) (expt 2 (1- p))) r)))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable sig sgn)
           :use ((:instance expo-unique (x r) (n (1- p)))
                 (:instance expo-shift (x r) (n q))
                 (:instance expo-minus (x (* r (expt 2 q)))))))))

(local (defthm nencode-lt
  (implies (and (stdfmt f) (bitp s) (integerp r) (integerp q)
                (<= (expt 2 (1- (prec f))) r) (< r (expt 2 (prec f)))
                (<= 0 (+ q (prec f) -1 (bias f)))
                (< (+ q (prec f) -1 (bias f)) (expt 2 (expw f))))
           (equal (nencode (* (if (= s 1) -1 1) r (expt 2 q)) f)
                  (+ (* s (expt 2 (+ (expw f) (prec f) -1)))
                     (* (+ q (prec f) -1 (bias f)) (expt 2 (1- (prec f))))
                     (- r (expt 2 (1- (prec f)))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (nencode sgn) (bias))
           :use (fmt-facts (:instance expo-scaled (p (prec f)))
                 (:instance cat3-mod (a (+ q (prec f) -1 (bias f))) (w (expw f)) (b r) (n (1- (prec f))))
                 (:instance bits-drop-top (n (1- (prec f)))))))))

; r = 2^p is the case where rounding carried into the next exponent; the same formula covers it.
(defthm nencode-val
  (implies (and (stdfmt f) (bitp s) (integerp r) (integerp q)
                (<= (expt 2 (1- (prec f))) r) (<= r (expt 2 (prec f)))
                (<= 0 (+ q (prec f) -1 (bias f)))
                (< (+ (if (= r (expt 2 (prec f))) 1 0) q (prec f) -1 (bias f)) (expt 2 (expw f))))
           (equal (nencode (* (if (= s 1) -1 1) r (expt 2 q)) f)
                  (+ (* s (expt 2 (+ (expw f) (prec f) -1)))
                     (* (+ q (prec f) -1 (bias f) -1) (expt 2 (1- (prec f))))
                     r)))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable bias) :cases ((= r (expt 2 (prec f)))))
          ("Subgoal 1" :use (fmt-facts (:instance nencode-lt (r (expt 2 (1- (prec f)))) (q (1+ q)))))
          ("Subgoal 2" :use (fmt-facts nencode-lt))))

(defthm dencode-val
  (implies (and (stdfmt f) (bitp s) (posp r) (< r (expt 2 (1- (prec f)))))
           (equal (dencode (* (if (= s 1) -1 1) r (expt 2 (- 2 (+ (bias f) (prec f))))) f)
                  (+ (* s (expt 2 (+ (expw f) (prec f) -1))) r)))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (dencode) (bias))
           :use (fmt-facts
                 (:instance sig-scaled (e (- 2 (+ (bias f) (prec f)))))
                 (:instance cat3 (a 0) (b r) (w (expw f)) (n (1- (prec f))))))))

(defthm zencode-val
  (implies (and (stdfmt f) (bitp s))
           (equal (zencode s f) (* s (expt 2 (+ (expw f) (prec f) -1)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (zencode binary-cat) (bias)) :use (fmt-facts))))

(defthm iencode-val
  (implies (and (stdfmt f) (bitp s))
           (equal (iencode s f)
                  (+ (* s (expt 2 (+ (expw f) (prec f) -1)))
                     (* (1- (expt 2 (expw f))) (expt 2 (1- (prec f)))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (iencode) (bias))
           :use (fmt-facts (:instance cat3 (a (1- (expt 2 (expw f)))) (b 0) (w (expw f)) (n (1- (prec f))))))))

(local (defthm expt-mono
  (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))
  :rule-classes nil))

(local (defund yy (m n) (* m (expt 2 (+ n -1 (- (expo m)))))))
(local (defund rr (m n mode) (mv-let (r x) (irnd m (+ (expo m) 1 (- n)) mode) (declare (ignore x)) r)))
(local (defund xx (m n mode) (mv-let (r x) (irnd m (+ (expo m) 1 (- n)) mode) (declare (ignore r)) x)))

(local (defthm yy-range
  (implies (and (posp m) (integerp n))
           (and (rationalp (yy m n)) (<= (expt 2 (1- n)) (yy m n)) (< (yy m n) (expt 2 n))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable yy)
                  :use ((:instance expo-lower-bound (x m)) (:instance expo-upper-bound (x m))
                        (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (<= a b) (< 0 c)) (<= (* a c) (* b c))))
                                   (a (expt 2 (expo m))) (b m) (c (expt 2 (+ n -1 (- (expo m))))))
                        (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< a b) (< 0 c)) (< (* a c) (* b c))))
                                   (a m) (b (expt 2 (1+ (expo m)))) (c (expt 2 (+ n -1 (- (expo m)))))))))))

(local (defthm rr-val
  (implies (and (posp m) (integerp n) (common-mode-p mode))
           (and (equal (rr m n mode)
                       (+ (fl (yy m n)) (rnd-inc mode (fl (yy m n)) (- (yy m n) (fl (yy m n))))))
                (integerp (rr m n mode))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable rr yy rnd-inc) :use ((:instance irnd-thm (sh (+ (expo m) 1 (- n)))))))))

(local (defthm rnd-inc-01 (and (natp (rnd-inc mode z r)) (<= (rnd-inc mode z r) 1))
  :rule-classes nil :hints (("Goal" :in-theory (enable rnd-inc)))))

(local (defthm fl-bounds
  (implies (and (rationalp y) (integerp a) (integerp b) (<= a y) (< y b))
           (and (<= a (fl y)) (<= (1+ (fl y)) b)))
  :rule-classes nil
  :hints (("Goal" :use ((:instance fl-def (x y)))))))

(local (defthm rr-bounds
  (implies (and (posp m) (integerp n) (common-mode-p mode))
           (and (integerp (rr m n mode))
                (<= 0 (rr m n mode))
                (implies (< 0 n) (and (<= (expt 2 (1- n)) (rr m n mode)) (<= (rr m n mode) (expt 2 n))))
                (implies (<= n 0) (<= (rr m n mode) 1))))
  :rule-classes nil
  :hints (("Goal" :cases ((< 0 n)) :in-theory (disable fl-def)
                  :use (rr-val yy-range (:instance expt-mono (a n) (b 0))
                        (:instance rnd-inc-01 (z (fl (yy m n))) (r (- (yy m n) (fl (yy m n)))))
                        (:instance fl-bounds (y (yy m n)) (a (expt 2 (1- n))) (b (expt 2 n)))
                        (:instance fl-bounds (y (yy m n)) (a 0) (b 1)))))))

(local (defthm rr-rnd
  (implies (and (posp m) (integerp e) (integerp n) (common-mode-p mode))
           (and (equal (rnd (* m (expt 2 e)) mode n) (* (rr m n mode) (expt 2 (+ (expo m) e 1 (- n)))))
                (equal (equal (xx m n mode) 0) (equal (rnd (* m (expt 2 e)) mode n) (* m (expt 2 e))))
                (bitp (xx m n mode))))
  :rule-classes nil
  :hints (("Goal" :use (irnd-is-rnd) :in-theory (enable rr xx)))))

(local (defund sg (s) (if (= s 1) -1 1)))

; both signs at once
(local (defthm rr-rnd-signed
  (implies (and (posp m) (integerp e) (integerp n) (common-mode-p mode) (bitp s))
           (let ((u (* (sg s) m (expt 2 e))) (mode2 (if (= s 1) (flip-mode mode) mode)))
             (and (equal (rnd u mode n) (* (sg s) (rr m n mode2) (expt 2 (+ (expo m) e 1 (- n)))))
                  (equal (equal (xx m n mode2) 0) (equal (rnd u mode n) u))
                  (bitp (xx m n mode2)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable sg)
           :use (rr-rnd (:instance rr-rnd (mode (flip-mode mode)))
                 (:instance rnd-minus (x (* m (expt 2 e)))))))))

(local (defthm expo-u
  (implies (and (posp m) (integerp e) (bitp s))
           (equal (expo (* (sg s) m (expt 2 e))) (+ (expo m) e)))
  :hints (("Goal" :in-theory (enable sg)
           :use ((:instance expo-shift (x m) (n e)) (:instance expo-minus (x (* m (expt 2 e)))))))))

(local (defthm drnd-signed
  (implies (and (posp m) (integerp e) (common-mode-p mode) (bitp s) (stdfmt f))
           (let ((u (* (sg s) m (expt 2 e))) (mode2 (if (= s 1) (flip-mode mode) mode))
                 (n (+ (prec f) (expo m) e (bias f) -1)))
             (and (equal (drnd u mode f) (* (sg s) (rr m n mode2) (expt 2 (- 2 (+ (bias f) (prec f))))))
                  (equal (equal (xx m n mode2) 0) (equal (drnd u mode f) u))
                  (bitp (xx m n mode2)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (drnd expo-spn) (bias (:e sg))) :do-not-induct t
           :use (fmt-facts expo-u (:instance rr-rnd-signed (n (+ (prec f) (expo m) e (bias f) -1))))))))

(local (defthm ash-pos (implies (and (integerp a) (natp k)) (equal (ash a k) (* a (expt 2 k))))
  :hints (("Goal" :use ((:instance ash-rewrite (i a) (c k)))))))

(local (defund ovfp (code f) (<= (* (1- (expt 2 (expw f))) (expt 2 (1- (prec f)))) code)))

; iround with the shifts written as products
(local (defthm iround-open
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f))
           (equal (iround s m e mode f)
                  (let* ((mode2 (if (= s 1) (flip-mode mode) mode))
                         (p (prec f)) (w (expw f)) (b (bias f))
                         (inf (* (1- (expt 2 w)) (expt 2 (1- p))))
                         (ee (+ (expo m) e))
                         (sub (< ee (- 1 b)))
                         (n (if sub (+ p ee b -1) p))
                         (r (rr m n mode2)) (x (xx m n mode2)) (r2 (rr m p mode2))
                         (code (+ r (* (if sub 0 (+ ee b -1)) (expt 2 (1- p)))))
                         (sign (* s (expt 2 (+ w p -1)))))
                    (if (ovfp code f)
                        (mv (+ sign (if (member mode2 '(rtz rdn)) (1- inf) inf)) 5)
                      (mv (+ sign code)
                          (cond ((= x 0) 0)
                                ((and sub (not (and (= ee (- b)) (= r2 (expt 2 p))))) 3)
                                (t 1)))))))
  :hints (("Goal" :in-theory (e/d (iround ovfp rr xx int-len-expo) (bias irnd)) :do-not-induct t
           :use (fmt-facts)))))

(local (defthm dbl (implies (integerp w) (equal (expt 2 w) (* 2 (expt 2 (1- w))))) :rule-classes nil))
(local (defthm dbl-2 (implies (and (rationalp y) (equal x (* 2 y)) (equal b (1- y))) (equal x (+ 2 (* 2 b)))) :rule-classes nil))
(local (defthmd two-w
  (implies (stdfmt f) (equal (expt 2 (expw f)) (+ 2 (* 2 (bias f)))))
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription)))
           :use (fmt-facts (:instance dbl (w (expw f)))
                 (:instance dbl-2 (x (expt 2 (expw f))) (y (expt 2 (1- (expw f)))) (b (bias f))))))))

(local (defthm lpn-val
  (implies (stdfmt f)
           (equal (lpn f) (* (1- (expt 2 (prec f))) (expt 2 (- (1+ (bias f)) (prec f))))))
  :hints (("Goal" :in-theory (e/d (lpn two-w) (bias)) :use (fmt-facts)))))

(local (defthm spn-val
  (implies (stdfmt f) (equal (spn f) (expt 2 (- 1 (bias f)))))
  :hints (("Goal" :in-theory (e/d (spn) (bias)) :use (fmt-facts)))))


(local (defthm mult-mono
  (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c))
           (and (equal (< (* a c) (* b c)) (< a b)) (equal (< (* c a) (* c b)) (< a b))))
  :rule-classes nil))

; the encoded result reaches infinity exactly when the rounded value passes the largest finite number
(local (defthm ovf-1
  (implies (and (integerp r) (posp p) (< 1 p) (posp b) (integerp ee)
                (<= (expt 2 (1- p)) r) (<= r (expt 2 p)))
           (equal (<= (* (+ 1 (* 2 b)) (expt 2 (1- p))) (+ r (* (+ ee b -1) (expt 2 (1- p)))))
                  (< (1- (expt 2 p)) (* r (expt 2 (- ee b))))))
  :rule-classes nil
  :hints (("Goal" :cases ((< b ee) (= ee b) (< ee b)))
          ("Subgoal 3" :use ((:instance expt-mono (a 1) (b (- ee b)))
                             (:instance mult-mono (a (1- (expt 2 (- ee b)))) (b 1) (c r))
                             (:instance mult-mono (a 0) (b (1- (- ee b))) (c (expt 2 (1- p)))))
                       :nonlinearp t)
          ("Subgoal 1" :use ((:instance expt-mono (a (- ee b)) (b -1)) (:instance expt-mono (a 0) (b (1- p)))
                             (:instance mult-mono (a (expt 2 (- ee b))) (b 1/2) (c r)))
                       :nonlinearp t))))

(local (defthm ovf-2
  (implies (and (integerp r) (stdfmt f) (integerp ee)
                (<= (expt 2 (1- (prec f))) r) (<= r (expt 2 (prec f))))
           (equal (ovfp (+ r (* (+ ee (bias f) -1) (expt 2 (1- (prec f))))) f)
                  (< (lpn f) (* r (expt 2 (+ ee 1 (- (prec f))))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (two-w ovfp) (bias))
           :use (fmt-facts (:instance ovf-1 (p (prec f)) (b (bias f)))
                 (:instance mult-mono (a (1- (expt 2 (prec f)))) (b (* r (expt 2 (- ee (bias f))))) (c (expt 2 (- (1+ (bias f)) (prec f))))))))))

(local (defthm at-least-1
  (implies (and (integerp r) (integerp p) (integerp q) (<= (expt 2 (1- p)) r) (<= 0 (+ q p -1)))
           (<= 1 (* r (expt 2 q))))
  :rule-classes nil
  :hints (("Goal" :use ((:instance expt-mono (a 0) (b (+ q p -1)))
                        (:instance (:theorem (implies (and (rationalp a) (rationalp r) (rationalp c) (<= a r) (< 0 c) (<= 1 (* a c))) (<= 1 (* r c))))
                                   (a (expt 2 (1- p))) (c (expt 2 q))))
           :nonlinearp t))))
(local (defthm not-tiny
  (implies (and (integerp r) (stdfmt f) (integerp ee) (<= (- 1 (bias f)) ee) (<= (expt 2 (1- (prec f))) r))
           (<= (spn f) (* r (expt 2 (+ ee 1 (- (prec f)))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable bias)
           :use (fmt-facts (:instance at-least-1 (p (prec f)) (q (+ ee (bias f) (- (prec f))))))))))

(local (defthm cancel-h
  (implies (and (< (+ r (* k h)) (* n h)) (<= (* j h) r) (< 0 h) (rationalp h) (rationalp r) (integerp k) (integerp j) (integerp n))
           (< (+ k j) n))
  :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm exp-in-range
  (implies (and (integerp r) (stdfmt f) (integerp ee) (<= (expt 2 (1- (prec f))) r)
                (not (ovfp (+ r (* (+ ee (bias f) -1) (expt 2 (1- (prec f))))) f)))
           (< (+ (if (= r (expt 2 (prec f))) 1 0) ee (bias f)) (expt 2 (expw f))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (ovfp two-w) (bias))
           :use (fmt-facts (:instance cancel-h (h (expt 2 (1- (prec f)))) (k (+ ee (bias f) -1)) (n (+ 1 (* 2 (bias f))))
                                      (j (if (= r (expt 2 (prec f))) 2 1))))))))

(local (defthm fmt-facts2
  (implies (stdfmt f)
           (and (formatp f) (not (explicitp f)) (integerp (prec f)) (< 1 (prec f))
                (integerp (expw f)) (< 1 (expw f)) (integerp (bias f)) (< 0 (bias f))))
  :hints (("Goal" :use (fmt-facts) :in-theory (disable bias)))
  :rule-classes nil))
(local (defthmd half-linear
  (implies (integerp p) (equal (expt 2 p) (* 2 (expt 2 (+ -1 p)))))
  :rule-classes ((:linear :trigger-terms ((expt 2 (+ -1 p)))))))
; the largest finite number is encoded just below infinity
(local (defthm maxfin-1
  (implies (and (stdfmt f) (bitp s))
           (let ((n (nencode (* (sg s) (lpn f)) f)) (i (1- (iencode s f))))
             (and (<= n i) (<= i n))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (two-w half-linear sg) (bias iencode))
           :use (fmt-facts2 iencode-val (:instance expt-mono (a 1) (b (prec f)))
                 (:instance nencode-val (r (1- (expt 2 (prec f)))) (q (- (1+ (bias f)) (prec f)))))))))
(local (defthm maxfin
  (implies (and (stdfmt f) (bitp s))
           (equal (nencode (* (sg s) (lpn f)) f) (1- (iencode s f))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable iencode lpn-val) :use (maxfin-1 iencode-val)))))

(local (defthm core-normal
  (implies (and (bitp s) (rationalp v) (< 0 v) (common-mode-p mode) (rationalp u) (rationalp (lpn f)) (rationalp (spn f))
                (equal (rnd u mode (prec f)) (* (sg s) v))
                (equal (< u 0) (= s 1)) (not (= u 0))
                (<= (spn f) v)
                (equal (equal x 0) (equal (rnd u mode (prec f)) u))
                (implies (<= v (lpn f)) (equal (nencode (* (sg s) v) f) c))
                (equal (nencode (* (sg s) (lpn f)) f) (1- (iencode s f))))
           (equal (rv-round u mode f)
                  (if (< (lpn f) v)
                      (mv (if (member (if (= s 1) (flip-mode mode) mode) '(rtz rdn)) (1- (iencode s f)) (iencode s f)) 5)
                    (mv c (if (= x 0) 0 1)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (rv-round sg sgn flip-mode common-mode-p ieee-rounding-mode-p) (iencode lpn-val spn-val))))))

(local (defthm core-sub
  (implies (and (bitp s) (rationalp v) (< 0 v) (rationalp d) (<= 0 d) (common-mode-p mode) (rationalp u) (rationalp (lpn f)) (rationalp (spn f))
                (equal (rnd u mode (prec f)) (* (sg s) v))
                (equal (drnd u mode f) (* (sg s) d))
                (equal (< u 0) (= s 1)) (not (= u 0)) (< 0 (spn f))
                (< (abs u) (spn f)) (<= v (spn f)) (<= (spn f) (lpn f))
                (implies (= v (spn f)) (= d (spn f)))
                (equal (equal x 0) (equal (drnd u mode f) u))
                (implies (= d 0) (equal (zencode s f) c))
                (implies (and (not (= d 0)) (not (= d (spn f)))) (equal (dencode (* (sg s) d) f) c))
                (implies (= d (spn f)) (equal (nencode (* (sg s) d) f) c)))
           (equal (rv-round u mode f)
                  (mv c (if (= x 0) 0 (if (= v (spn f)) 1 3)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (rv-round sg sgn) (iencode lpn-val spn-val))))))

(local (defund md (s mode) (if (= s 1) (flip-mode mode) mode)))
(local (defund uu (s m e) (* (sg s) m (expt 2 e))))
(local (defund sn (s f) (* s (expt 2 (+ (expw f) (prec f) -1)))))
(local (defund vn (s m e mode f) (* (rr m (prec f) (md s mode)) (expt 2 (+ (expo m) e 1 (- (prec f)))))))
(local (defund cn (s m e mode f) (+ (rr m (prec f) (md s mode)) (* (+ (+ (expo m) e) (bias f) -1) (expt 2 (1- (prec f)))))))
(local (defund nd (m e f) (+ (prec f) (expo m) e (bias f) -1)))
(local (defund ds (s m e mode f) (* (rr m (nd m e f) (md s mode)) (expt 2 (- 2 (+ (bias f) (prec f)))))))

(local (defthm common-md (implies (common-mode-p mode) (common-mode-p (md s mode)))
  :hints (("Goal" :in-theory (enable md)))))

(local (defthm uu-facts
  (implies (and (posp m) (integerp e) (bitp s))
           (and (rationalp (uu s m e)) (equal (< (uu s m e) 0) (= s 1)) (not (= (uu s m e) 0))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable uu sg)))))

(local (defthm vn-facts
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f))
           (and (rationalp (vn s m e mode f)) (< 0 (vn s m e mode f))
                (equal (rnd (uu s m e) mode (prec f)) (* (sg s) (vn s m e mode f)))
                (equal (equal (xx m (prec f) (md s mode)) 0) (equal (rnd (uu s m e) mode (prec f)) (uu s m e)))
                (<= (vn s m e mode f) (expt 2 (+ (expo m) e 1)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (uu vn md) (bias (:e sg)))
           :use (fmt-facts2 (:instance rr-rnd-signed (n (prec f)))
                 (:instance rr-bounds (n (prec f)) (mode (md s mode)))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (<= a b) (< 0 c)) (<= (* a c) (* b c))))
                            (a (rr m (prec f) (md s mode))) (b (expt 2 (prec f))) (c (expt 2 (+ (expo m) e 1 (- (prec f)))))))))))

(local (defthm vn-normal
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (<= (- 1 (bias f)) (+ (expo m) e)))
           (and (<= (spn f) (vn s m e mode f))
                (equal (ovfp (cn s m e mode f) f) (< (lpn f) (vn s m e mode f)))
                (implies (<= (vn s m e mode f) (lpn f))
                         (equal (nencode (* (sg s) (vn s m e mode f)) f) (+ (sn s f) (cn s m e mode f))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (vn cn sn sg) (bias spn-val lpn-val))
           :use (fmt-facts2
                 (:instance rr-bounds (n (prec f)) (mode (md s mode)))
                 (:instance not-tiny (r (rr m (prec f) (md s mode))) (ee (+ (expo m) e)))
                 (:instance ovf-2 (r (rr m (prec f) (md s mode))) (ee (+ (expo m) e)))
                 (:instance exp-in-range (r (rr m (prec f) (md s mode))) (ee (+ (expo m) e)))
                 (:instance nencode-val (r (rr m (prec f) (md s mode))) (q (+ (expo m) e 1 (- (prec f))))))))))

(local (defthm expt-mono-strict
  (implies (and (integerp a) (integerp b) (< a b)) (< (expt 2 a) (expt 2 b)))
  :rule-classes nil))
(local (defthm expt-trans
  (implies (and (rationalp x) (integerp a) (integerp b))
           (and (implies (and (<= x (expt 2 a)) (<= a b)) (<= x (expt 2 b)))
                (implies (and (< x (expt 2 a)) (<= a b)) (< x (expt 2 b)))
                (implies (and (<= x (expt 2 a)) (< a b)) (< x (expt 2 b)))))
  :rule-classes nil
  :hints (("Goal" :use (expt-mono expt-mono-strict)
           :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription)))))))

(local (defthm nd-range
  (implies (and (posp m) (integerp e) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (and (integerp (nd m e f)) (integerp (rr m (nd m e f) mode))
                (<= 0 (rr m (nd m e f) mode)) (<= (rr m (nd m e f) mode) (expt 2 (1- (prec f))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (nd) (bias))
           :use (fmt-facts2 (:instance rr-bounds (n (nd m e f)))
                 (:instance expt-trans (x (rr m (nd m e f) mode)) (a (nd m e f)) (b (1- (prec f))))
                 (:instance expt-trans (x (rr m (nd m e f) mode)) (a 0) (b (1- (prec f)))))))))

(local (defthm spn-le-lpn
  (implies (stdfmt f) (and (< 0 (spn f)) (rationalp (spn f)) (rationalp (lpn f)) (<= (spn f) (lpn f))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable bias)
           :use (fmt-facts2 (:instance expt-mono (a (- 1 (bias f))) (b (- (1+ (bias f)) (prec f))))
                 (:instance smallest-spn (x (lpn f))) nrepp-lpn positive-spn positive-lpn)))))

(local (defthm uu-small
  (implies (and (posp m) (integerp e) (bitp s) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (< (abs (uu s m e)) (spn f)))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (uu sg) (bias))
           :use (fmt-facts2 (:instance expo-upper-bound (x m))
                 (:instance expt-trans (x m) (a (+ 1 (expo m))) (b (- 1 (+ e (bias f)))))
                 (:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< a b) (< 0 c)) (< (* a c) (* b c))))
                            (a m) (b (expt 2 (- 1 (+ e (bias f))))) (c (expt 2 e))))))))

(local (defthm ds-facts
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (and (rationalp (ds s m e mode f)) (<= 0 (ds s m e mode f))
                (equal (drnd (uu s m e) mode f) (* (sg s) (ds s m e mode f)))
                (equal (equal (xx m (nd m e f) (md s mode)) 0) (equal (drnd (uu s m e) mode f) (uu s m e)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (uu ds md nd) (bias (:e sg)))
           :use (fmt-facts2 drnd-signed (:instance nd-range (mode (md s mode))))))))

(local (defthm vn-le-spn
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (<= (vn s m e mode f) (spn f)))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable bias)
           :use (fmt-facts2 vn-facts (:instance expt-trans (x (vn s m e mode f)) (a (+ (expo m) e 1)) (b (- 1 (bias f)))))))))

(local (defthm vn-spn-ds
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f)))
                (= (vn s m e mode f) (spn f)))
           (= (ds s m e mode f) (spn f)))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (sg) (bias spn-val))
           :use (fmt-facts2 vn-facts ds-facts uu-small uu-facts spn-le-lpn (:instance rnd-drnd-up (x (uu s m e))))))))

(local (defthm expt-cancel
  (implies (and (acl2-numberp k) (integerp c) (equal (* k (expt 2 (- c))) 1)) (equal k (expt 2 c)))
  :rule-classes nil
  :hints (("Goal" :use ((:instance (:theorem (implies (equal a 1) (equal (* a z) (fix z)))) (a (* k (expt 2 (- c)))) (z (expt 2 c))))))))

(local (defthm ds-code
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (let ((d (ds s m e mode f)) (c (+ (sn s f) (rr m (nd m e f) (md s mode)))))
             (and (implies (= d 0) (equal (zencode s f) c))
                  (implies (and (not (= d 0)) (not (= d (spn f)))) (equal (dencode (* (sg s) d) f) c))
                  (implies (= d (spn f)) (equal (nencode (* (sg s) d) f) c)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (sg ds sn) (bias))
           :use (fmt-facts2 zencode-val (:instance nd-range (mode (md s mode))) (:instance expt-mono (a 0) (b (1- (prec f))))
                 (:instance expt-cancel (k (rr m (nd m e f) (md s mode))) (c (1- (prec f))))
                 (:instance dencode-val (r (rr m (nd m e f) (md s mode))))
                 (:instance nencode-val (r (expt 2 (1- (prec f)))) (q (- 2 (+ (bias f) (prec f))))))))))

(local (defthm vn-spn-iff-1
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (equal e (- (+ (bias f) (expo m)))))
           (equal (= (vn s m e mode f) (spn f))
                  (= (rr m (prec f) (md s mode)) (expt 2 (prec f)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (vn) (bias))
           :use (fmt-facts2 (:instance rr-bounds (n (prec f)) (mode (md s mode)))
                 (:instance expt-cancel (k (rr m (prec f) (md s mode))) (c (prec f))))))))
(local (defthm vn-spn-iff
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (equal (= (vn s m e mode f) (spn f))
                  (and (= (+ (expo m) e) (- (bias f))) (= (rr m (prec f) (md s mode)) (expt 2 (prec f))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable bias) :cases ((equal e (- (+ (bias f) (expo m)))))
           :use (vn-spn-iff-1 fmt-facts2 vn-facts (:instance expt-trans (x (vn s m e mode f)) (a (+ (expo m) e 1)) (b (- 1 (bias f)))))))))

(local (defthm sub-no-ovf
  (implies (and (posp m) (integerp e) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (not (ovfp (rr m (nd m e f) mode) f)))
  :hints (("Goal" :in-theory (e/d (ovfp two-w) (bias)) :nonlinearp t
           :use (fmt-facts2 nd-range (:instance expt-mono (a 0) (b (1- (prec f)))))))))

(local (defthm iround-md
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f))
           (equal (iround s m e mode f)
                  (if (< (+ (expo m) e) (- 1 (bias f)))
                      (mv (+ (sn s f) (rr m (nd m e f) (md s mode)))
                          (cond ((= (xx m (nd m e f) (md s mode)) 0) 0)
                                ((and (= (+ (expo m) e) (- (bias f))) (= (rr m (prec f) (md s mode)) (expt 2 (prec f)))) 1)
                                (t 3)))
                    (if (ovfp (cn s m e mode f) f)
                        (mv (if (member (md s mode) '(rtz rdn)) (1- (iencode s f)) (iencode s f)) 5)
                      (mv (+ (sn s f) (cn s m e mode f)) (if (= (xx m (prec f) (md s mode)) 0) 0 1))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (md sn nd cn) (bias iround iround-open sub-no-ovf iencode))
           :use (fmt-facts2 iround-open iencode-val (:instance sub-no-ovf (mode (md s mode))) (:instance nd-range (mode (md s mode)))
                 (:instance rr-bounds (n (prec f)) (mode (md s mode))))))))

(local (defthm rv-round-sub
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (< (+ (expo m) e) (- 1 (bias f))))
           (equal (rv-round (uu s m e) mode f)
                  (mv (+ (sn s f) (rr m (nd m e f) (md s mode)))
                      (if (= (xx m (nd m e f) (md s mode)) 0) 0 (if (= (vn s m e mode f) (spn f)) 1 3)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (uu-facts vn-facts ds-facts uu-small vn-le-spn vn-spn-ds ds-code spn-le-lpn
                 (:instance core-sub (u (uu s m e)) (v (vn s m e mode f)) (d (ds s m e mode f))
                            (x (xx m (nd m e f) (md s mode))) (c (+ (sn s f) (rr m (nd m e f) (md s mode))))))))))

(local (defthm rv-round-normal
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f) (not (< (+ (expo m) e) (- 1 (bias f)))))
           (equal (rv-round (uu s m e) mode f)
                  (if (ovfp (cn s m e mode f) f)
                      (mv (if (member (md s mode) '(rtz rdn)) (1- (iencode s f)) (iencode s f)) 5)
                    (mv (+ (sn s f) (cn s m e mode f)) (if (= (xx m (prec f) (md s mode)) 0) 0 1)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(md))
           :use (uu-facts vn-facts vn-normal spn-le-lpn maxfin
                 (:instance core-normal (u (uu s m e)) (v (vn s m e mode f))
                            (x (xx m (prec f) (md s mode))) (c (+ (sn s f) (cn s m e mode f)))))))))

; The integer model is the specification.
(local (defthm iround-is-rv-round-uu
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f))
           (equal (iround s m e mode f) (rv-round (uu s m e) mode f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (iround-md rv-round-sub rv-round-normal vn-spn-iff)))))

(defthm iround-is-rv-round
  (implies (and (posp m) (integerp e) (bitp s) (common-mode-p mode) (stdfmt f))
           (equal (iround s m e mode f)
                  (rv-round (* (if (= s 1) -1 1) m (expt 2 e)) mode f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(uu sg)) :use (iround-is-rv-round-uu))))
