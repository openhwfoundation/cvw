; iround-base.lisp
;
; Purpose: Integer rounding model, and proof that its rounding step is the library function rnd
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "rvfp")
(local (include-book "arithmetic-5/top" :dir :system))

; Rounding decision: z is the integer part of the scaled value and r the fraction that is dropped.
(defund rnd-inc (mode z r)
  (case mode
    ((raz rup) (if (= r 0) 0 1))
    (rna (if (>= r 1/2) 1 0))
    (rne (if (or (> r 1/2) (and (= r 1/2) (not (evenp z)))) 1 0))
    (otherwise 0)))

(local (defthm sig-pos-rewrite
  (implies (and (rationalp x) (> x 0))
           (equal (sig x) (* x (expt 2 (- (expo x))))))
  :hints (("Goal" :in-theory (enable sig)))))

(local (defthm sgn-pos (implies (and (rationalp x) (> x 0)) (equal (sgn x) 1))
  :hints (("Goal" :in-theory (enable sgn)))))

(local (defthm cg-fl
  (implies (rationalp y)
           (equal (cg y) (if (integerp y) y (1+ (fl y)))))
  :hints (("Goal" :in-theory (enable cg)))))

; Every rounding mode is: scale so that the last kept bit has weight one, drop the fraction, maybe add one.
(defthmd rnd-as-inc
  (implies (and (rationalp x) (> x 0) (integerp n) (common-mode-p mode))
           (equal (rnd x mode n)
                  (let ((y (* x (expt 2 (+ n -1 (- (expo x)))))))
                    (* (+ (fl y) (rnd-inc mode (fl y) (- y (fl y))))
                       (expt 2 (+ (expo x) 1 (- n)))))))
  :hints (("Goal" :in-theory (enable rnd rtz raz rne rna rup rdn rnd-inc re common-mode-p ieee-rounding-mode-p))))

; m * 2^-sh rounded to an integer, for a natural m: result and inexact bit.
; g1 keeps one more bit than the result; very long shifts are cut to just past the end of m.
(defund irnd (m sh mode)
  (if (<= sh 0)
      (mv (ash m (- sh)) 0)
    (let* ((max (+ 2 (integer-length m)))
           (sh (if (< max sh) max sh))
           (g1 (ash m (- 1 sh)))
           (z (ash g1 -1))
           (g (logbitp 0 g1))
           (st (not (= (ash g1 (- sh 1)) m)))
           (inc (case mode
                  ((raz rup) (or g st))
                  (rna g)
                  (rne (and g (or st (logbitp 0 z))))
                  (otherwise nil))))
      (mv (+ z (if inc 1 0)) (if (or g st) 1 0)))))

; Round and encode (-1)^s * m * 2^e, for m > 0.
(defund iround (s m e mode f)
  (let* ((mode (if (= s 1) (flip-mode mode) mode))
         (p (prec f))
         (emin (- 1 (bias f)))
         (inf (ash (1- (ash 1 (expw f))) (1- p)))
         (ee (+ (1- (integer-length m)) e))
         (e1 (if (< ee emin) emin ee)))
    (mv-let (r x) (irnd m (- (- e1 (1- p)) e) mode)
      (mv-let (r2 x2) (irnd m (- (- ee (1- p)) e) mode)
        (declare (ignore x2))
        (let ((code (+ r (ash (- e1 emin) (1- p))))
              (sign (ash s (+ (expw f) (1- p)))))
          (if (<= inf code)
              (mv (+ sign (if (member mode '(rtz rdn)) (1- inf) inf)) 5)
            (mv (+ sign code)
                (cond ((= x 0) 0)
                      ((and (< ee emin) (not (and (= ee (1- emin)) (= r2 (ash 1 p))))) 3)
                      (t 1)))))))))

(defthmd int-len-expo
  (implies (posp m) (equal (integer-length m) (1+ (expo m))))
  :hints (("Goal" :use ((:instance expo-for-gl (x m))))))

(local (defthmd int-len-upper
  (implies (posp m) (< m (expt 2 (integer-length m))))
  :rule-classes :linear
  :hints (("Goal" :in-theory (enable int-len-expo) :use ((:instance expo-upper-bound (x m)))))))

(local (defthmd below-half
  (implies (and (rationalp m) (integerp k) (< m (expt 2 (1- k))))
           (< (* m (expt 2 (- k))) 1/2))
  :hints (("Goal" :use ((:instance (:theorem (implies (and (rationalp a) (rationalp b) (rationalp c) (< a b) (< 0 c)) (< (* a c) (* b c))))
                                   (a m) (b (expt 2 (1- k))) (c (expt 2 (- k)))))))))

(local (defthmd expt-mono
  (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))))

(local (defthmd int-len-upper-2
  (implies (and (posp m) (integerp k) (< (integer-length m) k))
           (< m (expt 2 (1- k))))
  :hints (("Goal" :use (int-len-upper (:instance expt-mono (a (integer-length m)) (b (1- k))))
                  :in-theory (union-theories (theory 'minimal-theory) '(posp natp (:type-prescription integer-length)))))))

(local (defthmd long-shift
  (implies (and (posp m) (integerp k) (< (integer-length m) k))
           (and (< 0 (* m (expt 2 (- k)))) (< (* m (expt 2 (- k))) 1/2)))
  :hints (("Goal" :use (int-len-upper-2 below-half)))))

(local (defthm fl-tiny
  (implies (and (rationalp y) (< 0 y) (< y 1)) (equal (fl y) 0))
  :hints (("Goal" :use ((:instance fl-unique (x y) (n 0)))))))

(local (defthm irnd-long
  (implies (and (posp m) (integerp sh) (common-mode-p mode) (< (+ 2 (integer-length m)) sh))
           (let ((y (* m (expt 2 (- sh)))))
             (equal (irnd m sh mode)
                    (mv (+ (fl y) (rnd-inc mode (fl y) (- y (fl y))))
                        (if (integerp y) 0 1)))))
  :hints (("Goal" :in-theory (enable irnd rnd-inc common-mode-p ieee-rounding-mode-p)
                  :use ((:instance long-shift (k sh))
                        (:instance long-shift (k (+ 1 (integer-length m)))))))))

; Halving a number whose integer part is known
(local (defthmd half-facts
  (implies (rationalp yy)
           (let* ((g1 (fl yy)) (z (fl (* 1/2 g1))))
             (and (equal (fl (* 1/2 yy)) z)
                  (equal (integerp (* 1/2 yy)) (and (equal g1 yy) (integerp (* 1/2 g1))))
                  (equal (- (* 1/2 yy) z)
                         (+ (* 1/2 (- yy g1)) (if (integerp (* 1/2 g1)) 0 1/2)))
                  (<= 0 (- yy g1)) (< (- yy g1) 1))))
  :hints (("Goal" :use ((:instance fl-unique (x (* 1/2 yy)) (n (fl (* 1/2 (fl yy)))))
                        (:instance fl-def (x yy))
                        (:instance fl-def (x (* 1/2 (fl yy)))))))))

(local (defthm irnd-short
  (implies (and (posp m) (integerp sh) (common-mode-p mode) (not (< (+ 2 (integer-length m)) sh)))
           (let ((y (* m (expt 2 (- sh)))))
             (equal (irnd m sh mode)
                    (mv (+ (fl y) (rnd-inc mode (fl y) (- y (fl y))))
                        (if (integerp y) 0 1)))))
  :hints (("Goal" :cases ((<= sh 0)))
          ("Subgoal 2" :in-theory (enable irnd rnd-inc common-mode-p ieee-rounding-mode-p)
             :use ((:instance half-facts (yy (* m (expt 2 (- 1 sh)))))))
          ("Subgoal 1" :in-theory (enable irnd rnd-inc common-mode-p ieee-rounding-mode-p)))))

(defthm irnd-thm
  (implies (and (posp m) (integerp sh) (common-mode-p mode))
           (let ((y (* m (expt 2 (- sh)))))
             (equal (irnd m sh mode)
                    (mv (+ (fl y) (rnd-inc mode (fl y) (- y (fl y))))
                        (if (integerp y) 0 1)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (disable irnd-long irnd-short) :use (irnd-long irnd-short))))

; The integer rounder computes rnd of m * 2^e, in units of the last kept bit.
(defthmd irnd-is-rnd
  (implies (and (posp m) (integerp e) (integerp n) (common-mode-p mode))
           (let ((q (+ (expo m) e 1 (- n))))
             (and (equal (rnd (* m (expt 2 e)) mode n)
                         (* (mv-nth 0 (irnd m (- q e) mode)) (expt 2 q)))
                  (equal (equal (mv-nth 1 (irnd m (- q e) mode)) 0)
                         (equal (rnd (* m (expt 2 e)) mode n) (* m (expt 2 e))))
                  (natp (mv-nth 0 (irnd m (- q e) mode)))
                  (bitp (mv-nth 1 (irnd m (- q e) mode))))))
  :hints (("Goal" :use ((:instance irnd-thm (sh (+ (expo m) 1 (- n))))
                        (:instance rnd-as-inc (x (* m (expt 2 e))))
                        (:instance expo-shift (x m) (n e)))
                  :in-theory (enable rnd-inc))))
