; arith.lisp
;
; Purpose: Integer models of the conversions, add, multiply and fused multiply-add, proved equal to the specification
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "order")
(include-book "isum")
(local (include-book "arithmetic-5/top" :dir :system))
; The rounder again, with the rounding mode as its RISC-V number.  Sign and mode are used only as bits.
(defund jrnd (m sh s md)
  (if (<= sh 0)
      (mv (ash m (- sh)) nil)
    (let* ((max (+ 2 (integer-length m)))
           (sh (if (< max sh) max sh))
           (g1 (ash m (- 1 sh)))
           (z (ash g1 -1))
           (g (logbitp 0 g1))
           (st (not (= (ash g1 (- sh 1)) m)))
           (inc (or (and (or (and (= md 3) (= s 0)) (and (= md 2) (= s 1))) (or g st))
                    (and (= md 4) g)
                    (and (= md 0) g (or st (logbitp 0 z))))))
      (mv (+ z (if inc 1 0)) (or g st)))))

(defund jround (s m e md f)
  (let* ((p (prec f))
         (emin (- 1 (bias f)))
         (inf (ash (1- (ash 1 (expw f))) (1- p)))
         (ee (+ (1- (integer-length m)) e))
         (e1 (if (< ee emin) emin ee)))
    (mv-let (r x) (jrnd m (- (- e1 (1- p)) e) s md)
      (mv-let (r2 x2) (jrnd m (- (- ee (1- p)) e) s md)
        (declare (ignore x2))
        (let ((code (+ r (ash (- e1 emin) (1- p))))
              (sign (if (= s 1) (ash 1 (+ (expw f) (1- p))) 0)))
          (if (<= inf code)
              (mv (+ sign (if (or (= md 1) (and (= md 2) (= s 0)) (and (= md 3) (= s 1))) (1- inf) inf)) 5)
            (mv (+ sign code)
                (cond ((not x) 0)
                      ((and (< ee emin) (not (and (= ee (1- emin)) (= r2 (ash 1 p))))) 3)
                      (t 1)))))))))

(local (defthm md-cases (implies (and (natp md) (<= md 4)) (or (= md 0) (= md 1) (= md 2) (= md 3) (= md 4))) :rule-classes nil))
(defthm jrnd-is
  (implies (and (bitp s) (natp md) (<= md 4))
           (equal (jrnd m sh s md)
                  (mv-let (r x) (irnd m sh (if (= s 1) (flip-mode (rv-mode md)) (rv-mode md))) (mv r (not (= x 0))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (jrnd irnd rv-mode flip-mode) (ash logbitp integer-length)) :use md-cases)))
(local (defthmd jrnd-rw
  (implies (and (bitp s) (natp md) (<= md 4))
           (equal (jrnd m sh s md)
                  (mv (mv-nth 0 (irnd m sh (if (= s 1) (flip-mode (rv-mode md)) (rv-mode md))))
                      (not (= (mv-nth 1 (irnd m sh (if (= s 1) (flip-mode (rv-mode md)) (rv-mode md)))) 0)))))
  :hints (("Goal" :in-theory (disable irnd jrnd rv-mode flip-mode) :use jrnd-is))))
(local (defthm ash-0 (equal (ash 0 n) 0)))
(local (defthm bit-cases (implies (bitp s) (or (= s 0) (= s 1))) :rule-classes nil))
(defthm jround-is-iround
  (implies (and (bitp s) (natp md) (<= md 4) (stdfmt f))
           (equal (jround s m e md f) (iround s m e (rv-mode md) f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :use (md-cases bit-cases)
           :in-theory (union-theories (theory 'minimal-theory)
             '(jround iround jrnd-rw rv-mode (:e rv-mode) (:e flip-mode) mv-nth (:e bitp) (:e natp) (:e member-equal) (:e eql) (:e zp) (:e binary-+) (:e not) (:e equal) (:e <) ash-0 car-cons cdr-cons)))))
(defthmd rv-round-is
  (implies (and (posp m) (integerp e) (bitp s) (natp md) (<= md 4) (stdfmt f))
           (equal (rv-round (* (if (= s 1) -1 1) m (expt 2 e)) (rv-mode md) f) (jround s m e md f)))
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(rv-mode common-mode-p ieee-rounding-mode-p member-equal (:e rv-mode) (:e common-mode-p) (:e ieee-rounding-mode-p)))
           :use (md-cases jround-is-iround (:instance iround-is-rv-round (mode (rv-mode md)))))))
(local (defthm common-md (implies (and (natp md) (<= md 4)) (common-mode-p (rv-mode md))) :hints (("Goal" :use md-cases :in-theory (enable common-mode-p ieee-rounding-mode-p rv-mode)))))

(local (defthm not-nan-inf-0
  (implies (stdfmt f) (and (integerp (iex x f)) (natp (isig x f)) (bitp (sgnf x f)) (equal (= (decode x f) 0) (= (isig x f) 0))))
  :rule-classes nil
  :hints (("Goal" :use (mag-facts decode-is-ival) :in-theory (disable decode stdfmt)))))
(local (defthm zerp-is
  (implies (and (stdfmt f) (codep x f)) (equal (zerp x f) (= (isig x f) 0)))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (zerp isig) (prec bias expw sigw width stdfmt)) :use mag-facts))))

(defund i-cvt-ff (x md from to)
  (cond ((snanp x from) (mv (qnan to) 16))
        ((nanp x from) (mv (qnan to) 0))
        ((infp x from) (mv (iencode (sgnf x from) to) 0))
        ((= (isig x from) 0) (mv (zencode (sgnf x from) to) 0))
        (t (jround (sgnf x from) (isig x from) (iex x from) md to))))
(defthmd rv-cvt-ff-is
  (implies (and (stdfmt from) (stdfmt to) (codep x from) (natp md) (<= md 4))
           (equal (rv-cvt-ff x (rv-mode md) from to) (i-cvt-ff x md from to)))
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(rv-cvt-ff i-cvt-ff posp natp))
           :use ((:instance zerp-is (f from)) (:instance not-nan-inf-0 (f from)) (:instance decode-is-ival (f from))
                 (:instance rv-round-is (f to) (s (sgnf x from)) (m (isig x from)) (e (iex x from)))))))

(defund i-cvt-if (i md f)
  (if (= i 0) (mv (zencode 0 f) 0) (jround (if (< i 0) 1 0) (abs i) 0 md f)))
(defthmd rv-cvt-if-is
  (implies (and (stdfmt f) (integerp i) (natp md) (<= md 4))
           (equal (rv-cvt-if i (rv-mode md) f) (i-cvt-if i md f)))
  :hints (("Goal" :in-theory (e/d (rv-cvt-if i-cvt-if) (jround stdfmt)) :use ((:instance rv-round-is (s (if (< i 0) 1 0)) (m (abs i)) (e 0))))))
; Float to integer
(defund i-rint (s m e md) ; magnitude of the rounded value, and inexact; a value with e over 64 is only known to be at least 2^64
  (if (<= 0 e) (mv (ash m (if (< 64 e) 64 e)) nil) (jrnd m (- e) s md)))
(defund i-cvt-fi (x md f lo hi)
  (cond ((nanp x f) (mv hi 16))
        ((infp x f) (mv (if (= (sgnf x f) 1) lo hi) 16))
        (t (mv-let (r nx) (i-rint (sgnf x f) (isig x f) (iex x f) md)
             (let ((r (if (= (sgnf x f) 1) (- r) r)))
               (cond ((< r lo) (mv lo 16)) ((> r hi) (mv hi 16)) (t (mv r (if nx 1 0)))))))))

(local (defthm half-odd (implies (and (rationalp y) (= (- y (fl y)) 1/2)) (and (equal (fl (- y)) (1- (- (fl y)))) (equal (fl (+ y 1/2)) (1+ (fl y))))) :rule-classes nil
  :hints (("Goal" :use ((:instance fl-unique (x (- y)) (n (1- (- (fl y))))) (:instance fl-unique (x (+ y 1/2)) (n (1+ (fl y)))))))))
(local (defthm fl-neg (implies (rationalp y) (equal (fl (- y)) (if (integerp y) (- y) (1- (- (fl y)))))) :rule-classes nil
  :hints (("Goal" :use ((:instance fl-unique (x (- y)) (n (1- (- (fl y))))) (:instance fl-def (x y)))))))
(local (defthm fl-half (implies (rationalp y) (equal (fl (+ y 1/2)) (if (< (- y (fl y)) 1/2) (fl y) (1+ (fl y))))) :rule-classes nil
  :hints (("Goal" :use ((:instance fl-unique (x (+ y 1/2)) (n (fl y))) (:instance fl-unique (x (+ y 1/2)) (n (1+ (fl y)))) (:instance fl-def (x y)))))))
(local (defthm rnd-int-pos
  (implies (and (rationalp y) (<= 0 y) (natp md) (<= md 4))
           (and (equal (rnd-int y (rv-mode md)) (+ (fl y) (rnd-inc (rv-mode md) (fl y) (- y (fl y)))))
                (equal (rnd-int (- y) (rv-mode md)) (- (+ (fl y) (rnd-inc (flip-mode (rv-mode md)) (fl y) (- y (fl y))))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (rnd-int rnd-inc flip-mode rv-mode cg) ()) :use (md-cases fl-neg fl-half (:instance fl-def (x y)) (:instance fl-neg (y (- y))))))))
(local (defthm common-flip-md (implies (and (natp md) (<= md 4)) (and (common-mode-p (rv-mode md)) (common-mode-p (flip-mode (rv-mode md))))) :rule-classes nil
   :hints (("Goal" :use md-cases :in-theory (enable flip-mode common-mode-p ieee-rounding-mode-p rv-mode)))))
(local (defthm rnd-int-0 (implies (and (natp md) (<= md 4)) (equal (rnd-int 0 (rv-mode md)) 0)) :rule-classes nil :hints (("Goal" :use md-cases :in-theory (enable rnd-int rv-mode)))))
(local (defthm rint-neg
  (implies (and (posp m) (integerp e) (< e 0) (bitp s) (natp md) (<= md 4))
           (let ((u (* (if (= s 1) -1 1) m (expt 2 e))))
             (and (equal (rnd-int u (rv-mode md)) (* (if (= s 1) -1 1) (mv-nth 0 (jrnd m (- e) s md))))
                  (equal (= (rnd-int u (rv-mode md)) u) (not (mv-nth 1 (jrnd m (- e) s md)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rnd-inc) (jrnd irnd rv-mode flip-mode rnd-int))
           :use (bit-cases common-flip-md jrnd-is (:instance jrnd-is (sh (- e))) (:instance irnd-thm (sh (- e)) (mode (if (= s 1) (flip-mode (rv-mode md)) (rv-mode md))))
                 (:instance rnd-int-pos (y (* m (expt 2 e)))))))))

(local (defthm rnd-int-int (implies (and (integerp u) (natp md) (<= md 4)) (equal (rnd-int u (rv-mode md)) u)) :rule-classes nil
  :hints (("Goal" :use md-cases :in-theory (enable rnd-int rv-mode cg)))))
(local (defthm expt-mono (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b))) :rule-classes nil))
(local (defthm big-prod (implies (and (posp m) (rationalp q) (rationalp b) (<= b q) (< 0 b)) (<= b (* m q))) :rule-classes nil :hints (("Goal" :nonlinearp t))))
(local (defthm int-shift (implies (and (integerp m) (natp e)) (integerp (* m (expt 2 e)))) :rule-classes nil))
(local (defthm ash-up (implies (and (integerp m) (natp k)) (equal (ash m k) (* m (expt 2 k)))) :rule-classes nil :hints (("Goal" :in-theory (enable ash)))))
(local (defthm mult-le (implies (and (rationalp a) (rationalp b) (rationalp c) (<= 0 c) (<= b a)) (<= (* c b) (* c a))) :rule-classes nil))
(local (defthm rint-pos
  (implies (and (natp m) (natp e) (bitp s) (natp md) (<= md 4) (rationalp lo) (rationalp hi) (<= lo 0) (<= 0 hi) (< (- (expt 2 64)) lo) (< hi (expt 2 64)))
           (let* ((sg (if (= s 1) -1 1)) (u (* sg m (expt 2 e))) (r (* sg (ash m (if (< 64 e) 64 e)))))
             (and (equal (rnd-int u (rv-mode md)) u) (equal (< u lo) (< r lo)) (equal (< hi u) (< hi r))
                  (or (= r u) (< r lo) (< hi r)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((< 64 e)) :in-theory (disable rnd-int ash rv-mode))
          ("Subgoal 2" :use (bit-cases int-shift (:instance ash-up (k e)) (:instance rnd-int-int (u (* (if (= s 1) -1 1) m (expt 2 e))))))
          ("Subgoal 1" :cases ((= m 0)) :use (bit-cases int-shift (:instance ash-up (k 64)) (:instance rnd-int-int (u (* (if (= s 1) -1 1) m (expt 2 e))))
               (:instance expt-mono (a 64) (b e)) (:instance big-prod (b (expt 2 64)) (q (expt 2 e))) (:instance big-prod (b (expt 2 64)) (q (expt 2 64))))))))
(local (defthm rint-zero (implies (and (natp md) (<= md 4) (integerp e) (< e 0) (bitp s)) (and (equal (mv-nth 0 (jrnd 0 (- e) s md)) 0) (not (mv-nth 1 (jrnd 0 (- e) s md))))) :rule-classes nil
  :hints (("Goal" :use (bit-cases md-cases) :in-theory (enable jrnd)))))
(local (defthm jrnd-int (integerp (mv-nth 0 (jrnd m sh s md))) :rule-classes (:rewrite :type-prescription) :hints (("Goal" :in-theory (enable jrnd)))))
(defthmd rv-cvt-fi-is
  (implies (and (stdfmt f) (codep x f) (natp md) (<= md 4) (integerp lo) (integerp hi) (< (- (expt 2 64)) lo) (<= lo 0) (<= 0 hi) (< hi (expt 2 64)))
           (equal (rv-cvt-fi x (rv-mode md) f lo hi) (i-cvt-fi x md f lo hi)))
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rv-cvt-fi i-cvt-fi i-rint) (jrnd rnd-int rv-mode decode stdfmt ash codep))
           :cases ((<= 0 (iex x f)) (= (isig x f) 0))
           :use (not-nan-inf-0 decode-is-ival (:instance rint-zero (e (iex x f)) (s (sgnf x f))) (:instance rnd-int-int (u 0))
                 (:instance rint-neg (m (isig x f)) (e (iex x f)) (s (sgnf x f)))
                 (:instance rint-pos (m (isig x f)) (e (iex x f)) (s (sgnf x f)))))))

; Add and fused multiply-add.  p is the product of the two significands, given by the caller.
(defund i-add (x y neg-y md f)
  (let ((xs (sgnf x f)) (ys (logxor neg-y (sgnf y f))))
    (cond ((or (snanp x f) (snanp y f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f)) (mv (qnan f) 0))
          ((infp x f) (if (and (infp y f) (not (= xs ys))) (mv (qnan f) 16) (mv (iencode xs f) 0)))
          ((infp y f) (mv (iencode ys f) 0))
          (t (mv-let (s m e) (isum xs (isig x f) (iex x f) ys (isig y f) (iex y f) (1+ (prec f)) (1+ (* 2 (prec f))))
               (if (= m 0) (mv (zencode (if (= xs ys) xs (if (= md 2) 1 0)) f) 0) (jround s m e md f)))))))
(defund i-mul (x y p md f)
  (let ((ps (logxor (sgnf x f) (sgnf y f))))
    (cond ((or (snanp x f) (snanp y f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f)) (mv (qnan f) 0))
          ((or (and (infp x f) (zerp y f)) (and (zerp x f) (infp y f))) (mv (qnan f) 16))
          ((or (infp x f) (infp y f)) (mv (iencode ps f) 0))
          ((= p 0) (mv (zencode ps f) 0))
          (t (jround ps p (+ (iex x f) (iex y f)) md f)))))
(defund i-fma (x y z p neg-p neg-z md f)
  (let ((ps (logxor neg-p (logxor (sgnf x f) (sgnf y f)))) (zs (logxor neg-z (sgnf z f)))
        (bad (or (and (infp x f) (zerp y f)) (and (zerp x f) (infp y f)))))
    (cond ((or bad (snanp x f) (snanp y f) (snanp z f)) (mv (qnan f) 16))
          ((or (nanp x f) (nanp y f) (nanp z f)) (mv (qnan f) 0))
          ((or (infp x f) (infp y f)) (if (and (infp z f) (not (= ps zs))) (mv (qnan f) 16) (mv (iencode ps f) 0)))
          ((infp z f) (mv (iencode zs f) 0))
          (t (mv-let (s m e) (isum ps p (+ (iex x f) (iex y f)) zs (isig z f) (iex z f) (1+ (prec f)) (1+ (* 3 (prec f))))
               (if (= m 0) (mv (zencode (if (= ps zs) ps (if (= md 2) 1 0)) f) 0) (jround s m e md f)))))))

(local (defthm sig-bound (implies (stdfmt f) (and (< (isig x f) (expt 2 (prec f))) (natp (prec f)))) :rule-classes nil :hints (("Goal" :use mag-facts :in-theory (disable stdfmt)))))
(local (defthm rne-rdn (implies (and (natp md) (<= md 4)) (equal (eql (rv-mode md) 'rdn) (= md 2))) :rule-classes nil :hints (("Goal" :use md-cases))))
(local (defthm isum-round
  (implies (and (stdfmt f) (natp md) (<= md 4) (natp mx) (natp my) (bitp sx) (bitp sy) (integerp ex) (integerp ey)
                (natp w) (< mx (expt 2 w)) (< my (expt 2 w)) (equal k (1+ (prec f))) (equal lim (+ w k)))
           (mv-let (s m e) (isum sx mx ex sy my ey k lim)
             (let ((u (+ (ival sx mx ex) (ival sy my ey))))
               (and (equal (= m 0) (= u 0))
                    (implies (not (= m 0)) (equal (jround s m e md f) (rv-round u (rv-mode md) f)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((and (= mx 0) (= my 0))) :in-theory (disable rv-mode isum jround iround stdfmt ival))
          ("Subgoal 2" :use (sig-bound common-flip-md (:instance isum-thm (mode (rv-mode md)))
             (:instance jround-is-iround (s (mv-nth 0 (isum sx mx ex sy my ey k lim))) (m (mv-nth 1 (isum sx mx ex sy my ey k lim))) (e (mv-nth 2 (isum sx mx ex sy my ey k lim))))))
          ("Subgoal 1" :in-theory (enable isum ival)))))
(defthmd rv-add-is
  (implies (and (stdfmt f) (codep x f) (codep y f) (bitp neg-y) (natp md) (<= md 4))
           (equal (rv-add x y neg-y (rv-mode md) f) (i-add x y neg-y md f)))
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rv-add i-add ival) (rv-mode isum jround decode stdfmt codep))
           :use (rne-rdn decode-is-ival (:instance decode-is-ival (x y)) not-nan-inf-0 (:instance not-nan-inf-0 (x y)) sig-bound (:instance sig-bound (x y))
                 (:instance isum-round (sx (sgnf x f)) (mx (isig x f)) (ex (iex x f)) (sy (logxor neg-y (sgnf y f))) (my (isig y f)) (ey (iex y f)) (w (prec f))
                   (k (1+ (prec f))) (lim (1+ (* 2 (prec f)))))))))

(local (defthm prod-bound (implies (and (natp a) (natp b) (posp q) (< a q) (< b q)) (and (natp (* a b)) (< (* a b) (* q q)))) :rule-classes nil :hints (("Goal" :nonlinearp t))))
(local (defthm expt-lift-1 (implies (natp p) (and (integerp p) (integerp (* 2 p)) (<= p (* 2 p)))) :rule-classes nil))
(local (defthm expt-lift (implies (and (rationalp x) (natp p) (< x (expt 2 p))) (< x (expt 2 (* 2 p)))) :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '((:type-prescription expt) (:type-prescription rationalp-expt-type-prescription) (:type-prescription acl2::expt-type-prescription-rationalp-base)))
           :use (expt-lift-1 (:instance expt-mono (a p) (b (* 2 p))))))))
(local (defthm prod-facts
  (implies (and (stdfmt f) (codep x f) (codep y f))
           (let ((p (* (isig x f) (isig y f))))
             (and (natp p) (< p (expt 2 (* 2 (prec f)))) (< (isig x f) (expt 2 (* 2 (prec f)))) (natp (* 2 (prec f)))
                  (equal (= p 0) (or (zerp x f) (zerp y f)))
                  (equal (* (decode x f) (decode y f))
                         (ival (logxor (sgnf x f) (sgnf y f)) p (+ (iex x f) (iex y f)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (ival) (decode stdfmt codep zerp))
           :use (decode-is-ival (:instance decode-is-ival (x y)) not-nan-inf-0 (:instance not-nan-inf-0 (x y)) zerp-is (:instance zerp-is (x y))
                 (:instance prod-bound (a (isig x f)) (b (isig y f)) (q (expt 2 (prec f)))) (:instance expt-lift (x (isig x f)) (p (prec f)))
                 sig-bound (:instance sig-bound (x y)))))))
(local (defthm bitp-xor (implies (and (bitp a) (bitp b)) (bitp (logxor a b))) :rule-classes nil))
(defthmd rv-mul-is
  (implies (and (stdfmt f) (codep x f) (codep y f) (natp md) (<= md 4) (equal p (* (isig x f) (isig y f))))
           (equal (rv-mul x y (rv-mode md) f) (i-mul x y p md f)))
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rv-mul i-mul ival) (rv-mode isum jround decode stdfmt codep zerp))
           :use (prod-facts not-nan-inf-0 (:instance not-nan-inf-0 (x y)) (:instance bitp-xor (a (sgnf x f)) (b (sgnf y f)))
                 (:instance rv-round-is (s (logxor (sgnf x f) (sgnf y f))) (m p) (e (+ (iex x f) (iex y f))))))))
(local (defthm neg-ival (implies (and (bitp n) (bitp s)) (equal (ival (logxor n s) m e) (* (if (= n 1) -1 1) (ival s m e)))) :rule-classes nil :hints (("Goal" :in-theory (enable ival)))))
(local (defthm decode-ival2 (implies (stdfmt f) (equal (decode x f) (ival (sgnf x f) (isig x f) (iex x f)))) :rule-classes nil :hints (("Goal" :in-theory (enable ival) :use decode-is-ival))))
(local (defthm fma-side (implies (stdfmt f) (and (integerp (+ (iex x f) (iex y f))) (< (isig z f) (expt 2 (* 2 (prec f)))) (equal (1+ (* 3 (prec f))) (+ (* 2 (prec f)) (1+ (prec f)))))) :rule-classes nil
  :hints (("Goal" :in-theory (disable stdfmt) :use (sig-bound (:instance sig-bound (x z)) not-nan-inf-0 (:instance not-nan-inf-0 (x y)) (:instance not-nan-inf-0 (x z)) (:instance expt-lift (x (isig z f)) (p (prec f))))))))
(defthmd rv-fma-is
  (implies (and (stdfmt f) (codep x f) (codep y f) (codep z f) (bitp neg-p) (bitp neg-z) (natp md) (<= md 4) (equal p (* (isig x f) (isig y f))))
           (equal (rv-fma x y z neg-p neg-z (rv-mode md) f) (i-fma x y z p neg-p neg-z md f)))
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(rv-fma i-fma associativity-of-*))
           :use (rne-rdn prod-facts fma-side (:instance decode-ival2 (x z)) not-nan-inf-0 (:instance not-nan-inf-0 (x y)) (:instance not-nan-inf-0 (x z)) (:instance sig-bound (x z))
                 (:instance bitp-xor (a (sgnf x f)) (b (sgnf y f))) (:instance bitp-xor (a neg-p) (b (logxor (sgnf x f) (sgnf y f)))) (:instance bitp-xor (a neg-z) (b (sgnf z f)))
                 (:instance neg-ival (n neg-p) (s (logxor (sgnf x f) (sgnf y f))) (m p) (e (+ (iex x f) (iex y f))))
                 (:instance neg-ival (n neg-z) (s (sgnf z f)) (m (isig z f)) (e (iex z f)))
                 (:instance isum-round (sx (logxor neg-p (logxor (sgnf x f) (sgnf y f)))) (mx p) (ex (+ (iex x f) (iex y f)))
                   (sy (logxor neg-z (sgnf z f))) (my (isig z f)) (ey (iex z f)) (w (* 2 (prec f))) (k (1+ (prec f))) (lim (1+ (* 3 (prec f)))))))))
