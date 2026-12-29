; karith.lisp
;
; Purpose: The arithmetic models again in a shape that suits a SAT solver, proved equal to the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "arith")
(local (include-book "arithmetic-5/top" :dir :system))
; What rounding to an integer means, as a function of the exact value
(local (defund ff (y s md) (mv (+ (fl y) (rnd-inc (if (= s 1) (flip-mode (rv-mode md)) (rv-mode md)) (fl y) (- y (fl y)))) (not (integerp y)))))

; Rounding at a fixed place sh > 0
(defund krnd (m sh s md)
  (let* ((g1 (ash m (- 1 sh)))
         (z (ash g1 -1))
         (g (logbitp 0 g1))
         (st (not (= (ash g1 (- sh 1)) m)))
         (inc (or (and (or (and (= md 3) (= s 0)) (and (= md 2) (= s 1))) (or g st))
                  (and (= md 4) g)
                  (and (= md 0) g (or st (logbitp 0 z))))))
    (mv (+ z (if inc 1 0)) (or g st))))

(local (defthm md-cases (implies (and (natp md) (<= md 4)) (or (= md 0) (= md 1) (= md 2) (= md 3) (= md 4))) :rule-classes nil))
(local (defthm bit-cases (implies (bitp s) (or (= s 0) (= s 1))) :rule-classes nil))
(local (defthm common-flip-md (implies (and (natp md) (<= md 4)) (and (common-mode-p (rv-mode md)) (common-mode-p (flip-mode (rv-mode md))))) :rule-classes nil
   :hints (("Goal" :use md-cases :in-theory (enable flip-mode common-mode-p ieee-rounding-mode-p rv-mode)))))
(local (defthm jrnd-ff
  (implies (and (posp m) (integerp sh) (bitp s) (natp md) (<= md 4)) (equal (jrnd m sh s md) (ff (* m (expt 2 (- sh))) s md)))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (ff) (jrnd irnd rv-mode flip-mode))
           :use (common-flip-md jrnd-is (:instance irnd-thm (mode (if (= s 1) (flip-mode (rv-mode md)) (rv-mode md)))))))))

(local (defthm half-facts
  (implies (rationalp yy)
           (let* ((g1 (fl yy)) (z (fl (* 1/2 g1))))
             (and (equal (fl (* 1/2 yy)) z)
                  (equal (integerp (* 1/2 yy)) (and (equal g1 yy) (integerp (* 1/2 g1))))
                  (equal (- (* 1/2 yy) z) (+ (* 1/2 (- yy g1)) (if (integerp (* 1/2 g1)) 0 1/2)))
                  (<= 0 (- yy g1)) (< (- yy g1) 1))))
  :rule-classes nil
  :hints (("Goal" :use ((:instance fl-unique (x (* 1/2 yy)) (n (fl (* 1/2 (fl yy))))) (:instance fl-def (x yy)) (:instance fl-def (x (* 1/2 (fl yy)))))))))
(local (defthm ash-facts
  (implies (and (posp m) (posp sh))
           (let* ((yy (* 2 m (expt 2 (- sh)))) (g1 (ash m (- 1 sh))))
             (and (equal g1 (fl yy)) (integerp g1) (equal (ash g1 -1) (fl (* 1/2 g1))) (equal (logbitp 0 g1) (not (integerp (* 1/2 g1))))
                  (equal (= (ash g1 (- sh 1)) m) (equal (fl yy) yy)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable ash logbitp fl)))))
(local (defthm logbitp-0 (implies (integerp k) (equal (logbitp 0 k) (not (integerp (* 1/2 k))))) :hints (("Goal" :in-theory (enable logbitp)))))
(local (defthm krnd-ff
  (implies (and (posp m) (posp sh) (bitp s) (natp md) (<= md 4)) (equal (krnd m sh s md) (ff (* m (expt 2 (- sh))) s md)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (ff krnd rnd-inc rv-mode flip-mode) (ash logbitp))
           :use (md-cases bit-cases ash-facts (:instance half-facts (yy (* 2 m (expt 2 (- sh))))))))))
(local (defthm ff-tiny
  (implies (and (rationalp y) (rationalp z) (< 0 y) (< y 1/2) (< 0 z) (< z 1/2)) (equal (ff y s md) (ff z s md)))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable ff rnd-inc) :use ((:instance fl-unique (x y) (n 0)) (:instance fl-unique (x z) (n 0)))))))

; Shift left until the top bit of an l-bit word is set, where l = 2^n; j counts the shift.
(defund pw2 (n) (if (zp n) 1 (* 2 (pw2 (1- n)))))
(defund nrm (x n l)
  (if (zp n) (mv x 0)
    (let* ((h (pw2 (1- n))) (z (= (ash x (- h l)) 0)) (x1 (if z (ash x h) x)))
      (mv-let (m j) (nrm x1 (1- n) l) (mv m (+ (if z h 0) j))))))
(local (defthm mult-lt (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c)) (equal (< (* a c) (* b c)) (< a b))) :rule-classes nil))
(local (defthm ash-neg (implies (and (integerp x) (integerp k) (<= k 0)) (equal (ash x k) (fl (* x (expt 2 k))))) :rule-classes nil :hints (("Goal" :in-theory (enable ash fl)))))
(local (defthm ash-pos (implies (and (integerp x) (integerp k) (<= 0 k)) (equal (ash x k) (* x (expt 2 k)))) :rule-classes nil :hints (("Goal" :in-theory (enable ash fl)))))
(local (defthm fl-0 (implies (and (rationalp y) (<= 0 y)) (equal (= (fl y) 0) (< y 1))) :rule-classes nil :hints (("Goal" :use ((:instance fl-unique (x y) (n 0)) (:instance fl-def (x y)))))))
(local (defthm exp-sum (implies (and (integerp a) (integerp b)) (equal (* (expt 2 a) (expt 2 b)) (expt 2 (+ a b)))) :rule-classes nil))
(local (defthm top-zero
  (implies (and (posp x) (integerp c)) (equal (< (* x (expt 2 (- c))) 1) (< x (expt 2 c))))
  :rule-classes nil
  :hints (("Goal" :use ((:instance mult-lt (a x) (b (expt 2 c)) (c (expt 2 (- c)))))))))
(local (defthm x-pos (implies (and (posp x) (natp h)) (posp (* x (expt 2 h)))) :rule-classes nil))
(local (defthm lin-1 (implies (and (posp h) (posp l) (<= (* 2 h) l))
     (and (integerp (- h l)) (<= (- h l) 0) (equal (- (- l h)) (- h l)) (integerp (- l h)) (integerp (- l (* 2 h))) (equal (+ (- l h) h) l) (equal (+ (- l (* 2 h)) h) (- l h)) (<= h l) (integerp h) (<= 0 h))) :rule-classes nil))
(local (defthm x-ok (implies (and (posp x) (integerp k)) (and (integerp x) (rationalp x) (rationalp (* x (expt 2 k))) (<= 0 (* x (expt 2 k))) (equal (* x (expt 2 0)) x) (rationalp (expt 2 k)) (< 0 (expt 2 k)))) :rule-classes nil))
(local (defthm nrm-step
  (implies (and (posp x) (posp l) (posp h) (<= (* 2 h) l) (< x (expt 2 l)) (<= (expt 2 (- l (* 2 h))) x))
           (let* ((z (= (ash x (- h l)) 0)) (x1 (if z (ash x h) x)))
             (and (posp x1) (< x1 (expt 2 l)) (<= (expt 2 (- l h)) x1) (equal x1 (* x (expt 2 (if z h 0)))) (<= h l))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp posp))
     :use (lin-1 (:instance ash-neg (k (- h l))) (:instance ash-pos (k h)) (:instance fl-0 (y (* x (expt 2 (- h l))))) (:instance top-zero (c (- l h))) x-pos
           (:instance x-ok (k (- h l))) (:instance x-ok (k h)) (:instance x-ok (k (- l h))) (:instance x-ok (k (- l (* 2 h)))) (:instance (:theorem (implies (posp h) (natp h))))
           (:instance mult-lt (a x) (b (expt 2 (- l h))) (c (expt 2 h))) (:instance mult-lt (b (expt 2 (- l (* 2 h)))) (a x) (c (expt 2 h)))
           (:instance exp-sum (a (- l h)) (b h)) (:instance exp-sum (a (- l (* 2 h))) (b h)))))))
(local (defthm pw2-pos (posp (pw2 n)) :rule-classes ((:type-prescription)) :hints (("Goal" :in-theory (enable pw2)))))
(local (defthm expt-add (implies (and (rationalp x) (integerp a) (integerp b)) (equal (* (* x (expt 2 a)) (expt 2 b)) (* x (expt 2 (+ a b))))) :rule-classes nil))
(defthm nrm-is
  (implies (and (posp x) (natp n) (posp l) (<= (pw2 n) l) (< x (expt 2 l)) (<= (expt 2 (- l (pw2 n))) x))
           (mv-let (m j) (nrm x n l)
             (and (natp j) (equal m (* x (expt 2 j))) (posp m) (< m (expt 2 l)) (<= (expt 2 (1- l)) m))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '((:induction nrm) nrm (:e nrm) mv-nth zp natp posp (:t pw2-pos) (:e pw2) (:e expt) car-cons cdr-cons (:t pw2)))
                  :induct (nrm x n l) :expand ((nrm x n l) (pw2 n)))
          ("Subgoal *1/2" :use ((:instance nrm-step (h (pw2 (1- n))))
              (:instance expt-add (a (if (= (ash x (- (pw2 (1- n)) l)) 0) (pw2 (1- n)) 0))
                (b (mv-nth 1 (nrm (if (= (ash x (- (pw2 (1- n)) l)) 0) (ash x (pw2 (1- n))) x) (1- n) l))))))
          ("Subgoal *1/1" :in-theory (enable nrm))))
; The rounder for the bit-level prover.  Needs 0 < m < 2^(2^n), prec < 2^n and prec < 62.
(defund kround (s m e md f n)
  (let* ((l (pw2 n)) (p (prec f)) (emin (- 1 (bias f)))
         (inf (ash (1- (ash 1 (expw f))) (1- p))))
    (mv-let (mm j) (nrm m n l)
      (let* ((ee (+ -1 l e (- j)))
             (d0 (- emin ee))
             (d (if (< 0 d0) (if (< (+ p 2) d0) (+ p 2) d0) 0))
             (e1 (if (< ee emin) emin ee)))
        (mv-let (r x) (krnd (ash mm (logand 63 (- (+ p 2) d))) (+ l 2) s md)
          (mv-let (r2 x2) (krnd mm (- l p) s md)
            (declare (ignore x2))
            (let ((code (+ r (ash (- e1 emin) (1- p))))
                  (sign (if (= s 1) (ash 1 (+ (expw f) (1- p))) 0)))
              (if (<= inf code)
                  (mv (+ sign (if (or (= md 1) (and (= md 2) (= s 0)) (and (= md 3) (= s 1))) (1- inf) inf)) 5)
                (mv (+ sign code)
                    (cond ((not x) 0)
                          ((and (< ee emin) (not (and (= ee (1- emin)) (= r2 (ash 1 p))))) 3)
                          (t 1)))))))))))

(local (defthm mask-63 (implies (and (integerp a) (<= 0 a) (< a 64)) (equal (logand 63 a) a)) :rule-classes nil
  :hints (("Goal" :use ((:instance bits-tail (x a) (i 5))) :in-theory (enable bvecp bits)) )))
(local (defthm len-nrm
  (implies (and (posp x) (natp j) (integerp l) (equal m (* x (expt 2 j))) (< m (expt 2 l)) (<= (expt 2 (1- l)) m)) (equal (integer-length x) (- l j)))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable integer-length) :use ((:instance int-len-expo (m x)) (:instance expo-unique (x x) (n (- (1- l) j)))
      (:instance mult-lt (a x) (b (expt 2 (- l j))) (c (expt 2 j))) (:instance mult-lt (b x) (a (expt 2 (- (1- l) j))) (c (expt 2 j))))))))
(local (defthm kr-shift
  (implies (and (posp m) (natp j) (posp p) (< p 62) (integerp d) (<= 0 d) (<= d (+ p 2)))
           (and (equal (ash (* m (expt 2 j)) (logand 63 (- (+ p 2) d))) (* m (expt 2 (+ j (- (+ p 2) d))))) (posp (* m (expt 2 (+ j (- (+ p 2) d)))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable ash logand) :use ((:instance mask-63 (a (- (+ p 2) d))) (:instance ash-pos (x (* m (expt 2 j))) (k (- (+ p 2) d))))))))
(local (defthm lt-mult (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (< a b)) (< (* a c) (* b c))) :rule-classes nil))
(local (defthm expt-mono (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b))) :rule-classes nil))
(local (defthm kr-tiny-0 (implies (and (integerp m) (integerp j) (integerp q)) (and (rationalp (* m (expt 2 j))) (rationalp (expt 2 q)) (< 0 (expt 2 q)) (equal (* 0 (expt 2 q)) 0) (rationalp (* (* m (expt 2 j)) (expt 2 q))))) :rule-classes nil))
(local (defthm kr-tiny-1
  (implies (and (integerp m) (integerp j) (integerp l) (integerp q) (< 0 (* m (expt 2 j))) (< (* m (expt 2 j)) (expt 2 l)) (<= (+ l q) -2))
           (and (< 0 (* (* m (expt 2 j)) (expt 2 q))) (< (* (* m (expt 2 j)) (expt 2 q)) 1/2)))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-rationalp-base) (:type-prescription acl2::expt-type-prescription-positive-base) (:e expt) (:e <)))
     :use (kr-tiny-0 (:instance lt-mult (a (* m (expt 2 j))) (b (expt 2 l)) (c (expt 2 q))) (:instance lt-mult (a 0) (b (* m (expt 2 j))) (c (expt 2 q))) (:instance expt-mono (a (+ l q)) (b -2)) (:instance exp-sum (a l) (b q)))))))
(local (defthm kr-tiny ; everything is below a quarter
  (implies (and (posp m) (natp j) (integerp l) (integerp k) (< (* m (expt 2 j)) (expt 2 l)) (<= k (- j (+ l 2))))
           (and (< 0 (* m (expt 2 k))) (< (* m (expt 2 k)) 1/2)))
  :rule-classes nil
  :hints (("Goal" :use ((:instance kr-tiny-1 (q (- k j))))))))
(local (defthm kr-1 ; the kept part
  (implies (and (posp m) (natp j) (integerp l) (posp p) (< p 62) (< p l) (integerp e) (integerp emin) (bitp s) (natp md) (<= md 4)
                (< (* m (expt 2 j)) (expt 2 l)) (posp (* m (expt 2 j))))
           (let* ((ee (+ -1 l e (- j))) (d0 (- emin ee)) (d (if (< 0 d0) (if (< (+ p 2) d0) (+ p 2) d0) 0)) (e1 (if (< ee emin) emin ee)))
             (equal (krnd (ash (* m (expt 2 j)) (logand 63 (- (+ p 2) d))) (+ l 2) s md)
                    (jrnd m (- (- e1 (1- p)) e) s md))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable krnd jrnd ash logand)
           :cases ((< (+ p 2) (- emin (+ -1 l e (- j))))))
          ("Subgoal 2" :use ((:instance kr-shift (d (if (< 0 (- emin (+ -1 l e (- j)))) (- emin (+ -1 l e (- j))) 0))) (:instance jrnd-ff (sh (- (- (if (< (+ -1 l e (- j)) emin) emin (+ -1 l e (- j))) (1- p)) e)))
               (:instance krnd-ff (sh (+ l 2)) (m (* m (expt 2 (+ j (- (+ p 2) (if (< 0 (- emin (+ -1 l e (- j)))) (- emin (+ -1 l e (- j))) 0)))))))))
          ("Subgoal 1" :use ((:instance kr-tiny (k (- (- (- emin (1- p)) e)))) (:instance kr-tiny (k (- j (+ l 2)))) (:instance kr-shift (d (+ p 2))) (:instance jrnd-ff (sh (- (- emin (1- p)) e))) (:instance krnd-ff (sh (+ l 2)) (m (* m (expt 2 j))))
               (:instance ff-tiny (y (* m (expt 2 (- (- (- emin (1- p)) e))))) (z (* m (expt 2 j) (expt 2 (- (+ l 2)))))))))))

(local (defthm kr-2 ; the part kept with an unbounded exponent
  (implies (and (posp m) (natp j) (integerp l) (posp p) (< p l) (integerp e) (bitp s) (natp md) (<= md 4) (posp (* m (expt 2 j))))
           (equal (krnd (* m (expt 2 j)) (- l p) s md) (jrnd m (- (- (+ -1 l e (- j)) (1- p)) e) s md)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable krnd jrnd)
           :use ((:instance krnd-ff (m (* m (expt 2 j))) (sh (- l p))) (:instance jrnd-ff (sh (- (- (+ -1 l e (- j)) (1- p)) e))))))))
(local (defthm stdfmt-ints (implies (stdfmt f) (and (posp (prec f)) (integerp (bias f)) (integerp (- 1 (bias f))))) :rule-classes nil :hints (("Goal" :in-theory (enable stdfmt prec bias expw formatp explicitp)))))
(local (defthm kr-sides
  (implies (and (posp m) (< m (expt 2 (pw2 n)))) (and (equal (expt 2 (- (pw2 n) (pw2 n))) 1) (<= 1 m) (<= (pw2 n) (pw2 n)) (integerp (pw2 n)))) :rule-classes nil))
(local (defthm ee-same (implies (and (integerp e) (integerp l) (integerp j)) (equal (+ (1- (- l j)) e) (+ -1 l e (- j)))) :rule-classes nil))
(defthmd kround-is
  (implies (and (posp m) (natp n) (integerp e) (bitp s) (natp md) (<= md 4) (stdfmt f) (< (prec f) 62) (< (prec f) (pw2 n)) (< m (expt 2 (pw2 n))))
           (equal (jround s m e md f) (kround s m e md f n)))
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(kround jround mv-nth car-cons cdr-cons zp (:e zp) (:e binary-+) (:e not) (:e equal) (:t pw2-pos) natp posp))
           :use (stdfmt-ints kr-sides (:instance ee-same (l (pw2 n)) (j (mv-nth 1 (nrm m n (pw2 n))))) (:instance nrm-is (x m) (l (pw2 n))) (:instance len-nrm (x m) (l (pw2 n)) (m (mv-nth 0 (nrm m n (pw2 n)))) (j (mv-nth 1 (nrm m n (pw2 n)))))
                 (:instance kr-1 (l (pw2 n)) (p (prec f)) (emin (- 1 (bias f))) (j (mv-nth 1 (nrm m n (pw2 n)))))
                 (:instance kr-2 (l (pw2 n)) (p (prec f)) (j (mv-nth 1 (nrm m n (pw2 n)))))))))
; The sum again, with the operands swapped before a single shift.  Needs lim < 256.
(defund ksum (sx mx ex sy my ey k lim)
  (let* ((sw (or (= mx 0) (and (not (= my 0)) (< ex ey))))
         (s1 (if sw sy sx)) (m1 (if sw my mx)) (e1 (if sw ey ex))
         (s2 (if sw sx sy)) (m2 (if sw mx my)) (e2 (if sw ex ey))
         (d (- e1 e2)))
    (cond ((= m2 0) (mv s1 m1 e1))
          ((< lim d) (mv s1 (if (= s1 s2) (1+ (* 2 (ash m1 k))) (1- (* 2 (ash m1 k)))) (- e1 (1+ k))))
          (t (let ((x (ash m1 (logand 255 d))))
               (cond ((= s1 s2) (mv s1 (+ x m2) e2))
                     ((< x m2) (mv s2 (- m2 x) e2))
                     (t (mv s1 (- x m2) e2))))))))
(local (defthm mask-255 (implies (and (integerp a) (<= 0 a) (< a 256)) (equal (logand 255 a) a))
  :hints (("Goal" :use ((:instance bits-tail (x a) (i 7))) :in-theory (enable bvecp bits)))))
(defthmd ksum-is
  (implies (and (natp mx) (natp my) (integerp ex) (integerp ey) (natp lim) (< lim 256))
           (equal (isum sx mx ex sy my ey k lim) (ksum sx mx ex sy my ey k lim)))
  :hints (("Goal" :do-not-induct t :in-theory (e/d (isum isum1 ksum) (ash logand)))))
(local (defthm x-nat (implies (and (natp x) (natp h)) (natp (* x (expt 2 h)))) :rule-classes nil))
(local (defthm ash-b1 (implies (and (natp a) (natp k) (natp kk) (natp w) (<= k kk)) (and (integerp a) (integerp k) (<= 0 k) (integerp w) (integerp (+ w k)) (integerp (+ w kk)) (<= (+ w k) (+ w kk)) (rationalp a) (< 0 (expt 2 k)) (rationalp (expt 2 k)) (rationalp (expt 2 w)))) :rule-classes nil))
(local (defthm ash-b (implies (and (natp a) (natp k) (natp kk) (<= k kk) (natp w) (< a (expt 2 w))) (and (natp (ash a k)) (< (ash a k) (expt 2 (+ w kk))))) :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(natp (:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-rationalp-base) (:type-prescription acl2::expt-type-prescription-positive-base)))
     :use (ash-b1 (:instance ash-pos (x a)) (:instance x-nat (x a) (h k)) (:instance lt-mult (b (expt 2 w)) (c (expt 2 k))) (:instance exp-sum (a w) (b k)) (:instance expt-mono (a (+ w k)) (b (+ w kk))))))))
(local (defthm expt-dbl2 (implies (integerp n) (equal (expt 2 (+ 1 n)) (* 2 (expt 2 n)))) :rule-classes nil))
(local (defthm bound-00 (implies (and (<= 0 a) (rationalp a) (rationalp b) (rationalp s) (rationalp q) (integerp ia) (integerp is) (equal ia a) (equal is s) (< a s) (< b q) (<= q s)) (and (< (+ a b) (* 2 s)) (< (1+ (* 2 a)) (* 2 s)) (< b (* 2 s)))) :rule-classes nil))
(local (defthm bound-0 (implies (and (natp a) (natp b) (natp w) (natp kk)) (and (<= 0 a) (integerp a) (integerp b) (rationalp a) (rationalp b) (integerp w) (integerp (+ w kk)) (<= w (+ w kk)) (integerp (expt 2 (+ w kk))) (rationalp (expt 2 w)) (rationalp (expt 2 (+ w kk))))) :rule-classes nil))
(local (defthm bound-1
  (implies (and (natp a) (natp b) (natp w) (natp kk) (< a (expt 2 (+ w kk))) (< b (expt 2 w)))
           (and (< (+ a b) (expt 2 (+ 1 w kk))) (< (1+ (* 2 a)) (expt 2 (+ 1 w kk))) (< b (expt 2 (+ 1 w kk)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-rationalp-base)))
     :use (bound-0 (:instance expt-mono (a w) (b (+ w kk))) (:instance expt-dbl2 (n (+ w kk))) (:instance bound-00 (ia a) (is (expt 2 (+ w kk))) (s (expt 2 (+ w kk))) (q (expt 2 w))))))))
(defthm ksum-bound
  (implies (and (natp mx) (natp my) (integerp ex) (integerp ey) (natp lim) (< lim 256) (natp w) (< mx (expt 2 w)) (< my (expt 2 w)) (natp k) (<= k lim))
           (and (integerp (mv-nth 1 (ksum sx mx ex sy my ey k lim))) (< (mv-nth 1 (ksum sx mx ex sy my ey k lim)) (expt 2 (+ 1 w lim)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (ksum) (ash logand ash-rewrite expt))
           :use (
             (:instance ash-b (a mx) (kk lim)) (:instance ash-b (a my) (kk lim)) (:instance ash-b (a mx) (k (- ex ey)) (kk lim)) (:instance ash-b (a my) (k (- ey ex)) (kk lim))
             (:instance bound-1 (a (ash mx k)) (b my) (kk lim)) (:instance bound-1 (a (ash my k)) (b mx) (kk lim))
             (:instance bound-1 (a (ash mx (- ex ey))) (b my) (kk lim)) (:instance bound-1 (a (ash my (- ey ex))) (b mx) (kk lim))))))
; Smallest of the word sizes 32 to 512 that holds w bits, as a power of two
(defund kn (w) (cond ((<= w 32) 5) ((<= w 64) 6) ((<= w 128) 7) ((<= w 256) 8) (t 9)))
(local (defthm kn-is (implies (and (natp w) (<= w 512)) (and (natp (kn w)) (<= w (pw2 (kn w))) (integerp (pw2 (kn w))))) :rule-classes nil :hints (("Goal" :in-theory (enable kn)))))
(local (defthm lt-pow-0 (implies (and (integerp m) (integerp a) (integerp b)) (and (rationalp m) (rationalp (expt 2 a)) (rationalp (expt 2 b)))) :rule-classes nil))
(local (defthm lt-pow (implies (and (integerp m) (integerp a) (integerp b) (< m (expt 2 a)) (<= a b)) (< m (expt 2 b))) :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-rationalp-base))) :use (expt-mono lt-pow-0)))))
(local (defthm kround-w
  (implies (and (posp m) (integerp e) (bitp s) (natp md) (<= md 4) (stdfmt f) (<= (prec f) 53) (natp w) (<= w 512) (< (prec f) w) (< m (expt 2 w)))
           (equal (jround s m e md f) (kround s m e md f (kn w))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable jround kround stdfmt prec expt) :use (kn-is stdfmt-ints (:instance lt-pow (a w) (b (pw2 (kn w)))) (:instance kround-is (n (kn w))))))))
(local (defthm sig-facts (implies (stdfmt f) (and (natp (isig x f)) (< (isig x f) (expt 2 (prec f))) (integerp (iex x f)) (bitp (sgnf x f)) (posp (prec f)) (< 1 (prec f)))) :rule-classes nil
  :hints (("Goal" :use mag-facts))))

(local (defthm f64 (implies (and (stdfmt from) (<= (prec from) 53)) (and (integerp (prec from)) (<= (prec from) 64) (< (prec from) 64) (integerp 64) (<= 64 512))) :rule-classes nil :hints (("Goal" :use (:instance sig-facts (f from))))))
(defund k-cvt-ff (x md from to)
  (cond ((snanp x from) (mv (qnan to) 16))
        ((nanp x from) (mv (qnan to) 0))
        ((infp x from) (mv (iencode (sgnf x from) to) 0))
        ((= (isig x from) 0) (mv (zencode (sgnf x from) to) 0))
        (t (kround (sgnf x from) (isig x from) (iex x from) md to (kn 64)))))
(defthmd rv-cvt-ff-k
  (implies (and (stdfmt from) (stdfmt to) (<= (prec from) 53) (<= (prec to) 53) (codep x from) (natp md) (<= md 4))
           (equal (rv-cvt-ff x (rv-mode md) from to) (k-cvt-ff x md from to)))
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(rv-cvt-ff-is i-cvt-ff k-cvt-ff natp posp (:e natp) (:e <)))
           :use ((:instance sig-facts (f from)) (:instance lt-pow (m (isig x from)) (a (prec from)) (b 64)) (:instance kround-w (s (sgnf x from)) (m (isig x from)) (e (iex x from)) (f to) (w 64)) f64 (:instance f64 (from to))))))

(defund k-cvt-if (i md f)
  (if (= i 0) (mv (zencode 0 f) 0) (kround (if (< i 0) 1 0) (abs i) 0 md f (kn 64))))
(local (defthm abs-ok (implies (and (integerp i) (not (= i 0)) (< (- (expt 2 64)) i) (< i (expt 2 64))) (and (integerp (abs i)) (< 0 (abs i)) (< (abs i) (expt 2 64)) (bitp (if (< i 0) 1 0)))) :rule-classes nil))
(defthmd rv-cvt-if-k
  (implies (and (stdfmt f) (<= (prec f) 53) (integerp i) (< (- (expt 2 64)) i) (< i (expt 2 64)) (natp md) (<= md 4))
           (equal (rv-cvt-if i (rv-mode md) f) (k-cvt-if i md f)))
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(rv-cvt-if-is i-cvt-if k-cvt-if natp posp (:e natp) (:e <) (:e integerp)))
           :use (abs-ok sig-facts (:instance f64 (from f)) (:instance kround-w (s (if (< i 0) 1 0)) (m (abs i)) (e 0) (w 64))))))

(defund k-add (x y neg-y md f)
  (let ((xs (sgnf x f)) (ys (logxor neg-y (sgnf y f))))
    (cond ((or (snanp x f) (snanp y f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f)) (mv (qnan f) 0))
          ((infp x f) (if (and (infp y f) (not (= xs ys))) (mv (qnan f) 16) (mv (iencode xs f) 0)))
          ((infp y f) (mv (iencode ys f) 0))
          (t (mv-let (s m e) (ksum xs (isig x f) (iex x f) ys (isig y f) (iex y f) (1+ (prec f)) (1+ (* 2 (prec f))))
               (if (= m 0) (mv (zencode (if (= xs ys) xs (if (= md 2) 1 0)) f) 0) (kround s m e md f (kn (+ 2 (* 3 (prec f)))))))))))
(local (defthm ksum-types
  (implies (and (natp mx) (natp my) (bitp sx) (bitp sy) (integerp ex) (integerp ey) (natp k) (natp lim) (< lim 256))
           (mv-let (s m e) (ksum sx mx ex sy my ey k lim) (and (natp m) (bitp s) (integerp e))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (ksum) (logand)) :use ((:instance x-nat (x mx) (h k)) (:instance x-nat (x my) (h k)))))))
(local (defthm nat-sum (implies (and (natp w) (natp lim)) (natp (+ 1 w lim))) :rule-classes nil))
(local (defthm ksum-kround
  (implies (and (natp mx) (natp my) (bitp sx) (bitp sy) (integerp ex) (integerp ey) (natp w) (< mx (expt 2 w)) (< my (expt 2 w)) (natp k) (<= k lim) (natp lim) (< lim 256)
                (natp md) (<= md 4) (stdfmt f) (<= (prec f) 53) (<= (+ 1 w lim) 512) (< (prec f) (+ 1 w lim)))
           (and (equal (isum sx mx ex sy my ey k lim) (ksum sx mx ex sy my ey k lim))
                (mv-let (s m e) (ksum sx mx ex sy my ey k lim)
                  (implies (not (= m 0)) (equal (jround s m e md f) (kround s m e md f (kn (+ 1 w lim))))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp posp (:e natp) (:e <)))
           :use (ksum-types ksum-bound ksum-is nat-sum
              (:instance kround-w (s (mv-nth 0 (ksum sx mx ex sy my ey k lim))) (m (mv-nth 1 (ksum sx mx ex sy my ey k lim))) (e (mv-nth 2 (ksum sx mx ex sy my ey k lim))) (w (+ 1 w lim))))))))
(local (defthm bitp-xor (implies (and (bitp a) (bitp b)) (bitp (logxor a b))) :rule-classes nil))
(local (defthm add-widths (implies (and (stdfmt f) (<= (prec f) 53)) (let ((p (prec f))) (and (natp p) (natp (1+ p)) (natp (1+ (* 2 p))) (<= (1+ p) (1+ (* 2 p))) (< (1+ (* 2 p)) 256)
    (equal (+ 1 p (1+ (* 2 p))) (+ 2 (* 3 p))) (<= (+ 1 p (1+ (* 2 p))) 512) (< p (+ 1 p (1+ (* 2 p))))))) :rule-classes nil :hints (("Goal" :use sig-facts :in-theory (disable stdfmt prec)))))
(defthmd rv-add-k
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (codep y f) (bitp neg-y) (natp md) (<= md 4))
           (equal (rv-add x y neg-y (rv-mode md) f) (k-add x y neg-y md f)))
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(rv-add-is i-add k-add))
           :use (add-widths sig-facts (:instance sig-facts (x y)) (:instance bitp-xor (a neg-y) (b (sgnf y f)))
             (:instance ksum-kround (sx (sgnf x f)) (mx (isig x f)) (ex (iex x f)) (sy (logxor neg-y (sgnf y f))) (my (isig y f)) (ey (iex y f)) (w (prec f)) (k (1+ (prec f))) (lim (1+ (* 2 (prec f)))))))))

; Rounding to an integer.  m < 2^p, p < 62; a value with e over 64 is only known to be at least 2^64.
(defund krint (s m e md p)
  (if (<= 0 e) (mv (ash m (if (< 64 e) 64 (logand 127 e))) nil)
    (krnd (ash m (logand 63 (- (+ p 2) (if (< (+ p 2) (- e)) (+ p 2) (- e))))) (+ p 2) s md)))
(local (defthm mask-127 (implies (and (integerp a) (<= 0 a) (< a 128)) (equal (logand 127 a) a)) :rule-classes nil
  :hints (("Goal" :use ((:instance bits-tail (x a) (i 6))) :in-theory (enable bvecp bits)))))
(local (defthm krint-neg
  (implies (and (posp m) (integerp e) (< e 0) (posp p) (< p 62) (< m (expt 2 p)) (bitp s) (natp md) (<= md 4))
           (equal (krnd (ash m (logand 63 (- (+ p 2) (if (< (+ p 2) (- e)) (+ p 2) (- e))))) (+ p 2) s md) (jrnd m (- e) s md)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable krnd jrnd ash logand) :cases ((< (+ p 2) (- e))))
          ("Subgoal 2" :use ((:instance kr-shift (j 0) (d (- e))) (:instance jrnd-ff (sh (- e))) (:instance krnd-ff (sh (+ p 2)) (m (* m (expt 2 (- (+ p 2) (- e))))))))
          ("Subgoal 1" :use ((:instance kr-shift (j 0) (d (+ p 2))) (:instance jrnd-ff (sh (- e))) (:instance krnd-ff (sh (+ p 2)))
               (:instance kr-tiny (j 0) (l p) (k e)) (:instance kr-tiny (j 0) (l p) (k (- (+ p 2)))) (:instance ff-tiny (y (* m (expt 2 e))) (z (* m (expt 2 (- (+ p 2)))))))))))
(local (defthm krint-is
  (implies (and (posp m) (integerp e) (posp p) (< p 62) (< m (expt 2 p)) (bitp s) (natp md) (<= md 4))
           (equal (i-rint s m e md) (krint s m e md p)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (i-rint krint) (krnd jrnd ash logand)) :use (krint-neg (:instance mask-127 (a e)))))))
(local (defthm irint-0
  (implies (and (integerp e) (bitp s) (natp md) (<= md 4)) (and (equal (mv-nth 0 (i-rint s 0 e md)) 0) (equal (mv-nth 1 (i-rint s 0 e md)) nil)))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable i-rint jrnd) :use (md-cases bit-cases)))))
(defund k-cvt-fi (x md f lo hi)
  (cond ((nanp x f) (mv hi 16))
        ((infp x f) (mv (if (= (sgnf x f) 1) lo hi) 16))
        ((= (isig x f) 0) (mv 0 0))
        (t (mv-let (r nx) (krint (sgnf x f) (isig x f) (iex x f) md (prec f))
             (let ((r (if (= (sgnf x f) 1) (- r) r)))
               (cond ((< r lo) (mv lo 16)) ((> r hi) (mv hi 16)) (t (mv r (if nx 1 0)))))))))
(defthmd rv-cvt-fi-k
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (natp md) (<= md 4) (integerp lo) (integerp hi) (< (- (expt 2 64)) lo) (<= lo 0) (<= 0 hi) (< hi (expt 2 64)))
           (equal (rv-cvt-fi x (rv-mode md) f lo hi) (k-cvt-fi x md f lo hi)))
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rv-cvt-fi-is i-cvt-fi k-cvt-fi) (rv-cvt-fi i-rint krint nanp infp sgnf isig iex stdfmt prec codep rv-mode))
           :use (sig-facts (:instance irint-0 (s (sgnf x f)) (e (iex x f))) (:instance krint-is (s (sgnf x f)) (m (isig x f)) (e (iex x f)) (p (prec f)))))))

(local (defthm prod-lt (implies (and (natp a) (natp b) (natp c) (< a c) (< b c)) (and (natp (* a b)) (< (* a b) (* c c)))) :rule-classes nil
  :hints (("Goal" :nonlinearp t))))
(local (defthm prod-w
  (implies (and (stdfmt f) (<= (prec f) 53))
           (let ((p (prec f)) (m (* (isig x f) (isig y f))))
             (and (natp m) (< m (expt 2 (* 2 p))) (natp (* 2 p)) (<= (* 2 p) 512) (< p (* 2 p)) (integerp (+ (iex x f) (iex y f))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable stdfmt prec isig iex) :do-not-induct t
     :use (sig-facts (:instance sig-facts (x y)) (:instance prod-lt (a (isig x f)) (b (isig y f)) (c (expt 2 (prec f)))) (:instance exp-sum (a (prec f)) (b (prec f))))))))
(defund k-mul (x y p md f)
  (let ((ps (logxor (sgnf x f) (sgnf y f))))
    (cond ((or (snanp x f) (snanp y f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f)) (mv (qnan f) 0))
          ((or (and (infp x f) (zerp y f)) (and (zerp x f) (infp y f))) (mv (qnan f) 16))
          ((or (infp x f) (infp y f)) (mv (iencode ps f) 0))
          ((= p 0) (mv (zencode ps f) 0))
          (t (kround ps p (+ (iex x f) (iex y f)) md f (kn (* 2 (prec f))))))))
(local (defthm nat-pos (implies (and (natp p) (not (= p 0))) (posp p)) :rule-classes nil))
(defthmd rv-mul-k
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (codep y f) (natp md) (<= md 4) (equal p (* (isig x f) (isig y f))))
           (equal (rv-mul x y (rv-mode md) f) (k-mul x y p md f)))
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(rv-mul-is i-mul k-mul))
           :use (prod-w sig-facts (:instance sig-facts (x y)) nat-pos (:instance bitp-xor (a (sgnf x f)) (b (sgnf y f)))
             (:instance kround-w (s (logxor (sgnf x f) (sgnf y f))) (m p) (e (+ (iex x f) (iex y f))) (w (* 2 (prec f))))))))

(defund k-fma (x y z p neg-p neg-z md f)
  (let ((ps (logxor neg-p (logxor (sgnf x f) (sgnf y f)))) (zs (logxor neg-z (sgnf z f)))
        (bad (or (and (infp x f) (zerp y f)) (and (zerp x f) (infp y f)))))
    (cond ((or bad (snanp x f) (snanp y f) (snanp z f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f) (nanp z f)) (mv (qnan f) 0))
          ((or (infp x f) (infp y f)) (if (and (infp z f) (not (= ps zs))) (mv (qnan f) 16) (mv (iencode ps f) 0)))
          ((infp z f) (mv (iencode zs f) 0))
          (t (mv-let (s m e) (ksum ps p (+ (iex x f) (iex y f)) zs (isig z f) (iex z f) (1+ (prec f)) (1+ (* 3 (prec f))))
               (if (= m 0) (mv (zencode (if (= ps zs) ps (if (= md 2) 1 0)) f) 0) (kround s m e md f (kn (+ 2 (* 5 (prec f)))))))))))
(local (defthm fma-widths (implies (and (stdfmt f) (<= (prec f) 53)) (let ((p (prec f))) (and (natp (1+ p)) (natp (1+ (* 3 p))) (<= (1+ p) (1+ (* 3 p))) (< (1+ (* 3 p)) 256) (integerp p) (integerp (* 2 p)) (<= p (* 2 p))
    (equal (+ 1 (* 2 p) (1+ (* 3 p))) (+ 2 (* 5 p))) (<= (+ 1 (* 2 p) (1+ (* 3 p))) 512) (< p (+ 1 (* 2 p) (1+ (* 3 p))))))) :rule-classes nil :hints (("Goal" :use sig-facts :in-theory (disable stdfmt prec)))))
(local (defthm nat-int (implies (natp a) (integerp a)) :rule-classes nil))
(defthmd rv-fma-k
  (implies (and (stdfmt f) (<= (prec f) 53) (codep x f) (codep y f) (codep z f) (bitp neg-p) (bitp neg-z) (natp md) (<= md 4) (equal p (* (isig x f) (isig y f))))
           (equal (rv-fma x y z neg-p neg-z (rv-mode md) f) (k-fma x y z p neg-p neg-z md f)))
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(rv-fma-is i-fma k-fma))
           :use (prod-w fma-widths sig-facts (:instance sig-facts (x y)) (:instance sig-facts (x z)) (:instance nat-int (a (isig z f)))
             (:instance lt-pow (m (isig z f)) (a (prec f)) (b (* 2 (prec f))))
             (:instance bitp-xor (a (sgnf x f)) (b (sgnf y f))) (:instance bitp-xor (a neg-p) (b (logxor (sgnf x f) (sgnf y f)))) (:instance bitp-xor (a neg-z) (b (sgnf z f)))
             (:instance ksum-kround (sx (logxor neg-p (logxor (sgnf x f) (sgnf y f)))) (mx p) (ex (+ (iex x f) (iex y f)))
               (sy (logxor neg-z (sgnf z f))) (my (isig z f)) (ey (iex z f)) (w (* 2 (prec f))) (k (1+ (prec f))) (lim (1+ (* 3 (prec f)))))))))
