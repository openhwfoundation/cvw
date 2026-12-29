; product.lisp
;
; Purpose: Facts about the significand product, which stand in for the multiplier in the bit-level proofs
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "karith")
; What the multiplier is given: a significand, aligned to the top of 53 bits.
(defund mul-in (x f) (ash (isig x f) (- 53 (prec f))))
; Facts true of every product p of the two significands (prod-ok-product), so that the solver need not multiply.
(defund prod-ok (p x y f)
  (let* ((n (prec f)) (mx (isig x f)) (my (isig y f)))
    (and (unsigned-byte-p (* 2 n) p)
         (iff (equal p 0) (or (equal mx 0) (equal my 0)))
         (implies (<= (expt 2 (1- n)) mx) (and (<= (ash my (1- n)) p) (<= p (ash my n))))
         (implies (<= (expt 2 (1- n)) my) (and (<= (ash mx (1- n)) p) (<= p (ash mx n)))))))
; The multiplier's output for the product p; for special operands it may be anything.
(defund prod-in (p x y f mulp) (if (and (finp x f) (finp y f)) (ash p (* 2 (- 53 (prec f)))) mulp))
; The same for x + y = x * 1 + y
(defund add-in (x f mulp) (if (finp x f) (ash (mul-in x f) 52) mulp))
; The effective rounding mode, as its RISC-V number
(defund eff-rm (rm frm) (if (= rm 7) frm rm))

(local (include-book "arithmetic-5/top" :dir :system))
(local (defthm sig-b (implies (stdfmt f) (and (natp (isig x f)) (< (isig x f) (expt 2 (prec f))) (posp (prec f)))) :rule-classes nil :hints (("Goal" :use mag-facts))))
(local (defthm mono (implies (and (natp a) (natp b) (natp c) (natp d) (<= a c) (<= b d)) (<= (* a b) (* c d))) :rule-classes nil :hints (("Goal" :nonlinearp t))))
(local (defthm mono-s (implies (and (natp a) (natp b) (natp c) (< a c) (< b c)) (< (* a b) (* c c))) :rule-classes nil :hints (("Goal" :nonlinearp t))))
(local (defthm sq (implies (integerp n) (equal (* (expt 2 n) (expt 2 n)) (expt 2 (* 2 n)))) :rule-classes nil))
(local (defthm natexp (implies (natp n) (natp (expt 2 n))) :rule-classes nil))
(local (defthm p-ints (implies (stdfmt f) (and (integerp (1- (prec f))) (natp (1- (prec f))) (integerp (* 2 (prec f))) (natp (* 2 (prec f))))) :rule-classes nil :hints (("Goal" :use sig-b))))
(local (defthm zero-prod (implies (and (natp a) (natp b)) (and (natp (* a b)) (iff (equal (* a b) 0) (or (equal a 0) (equal b 0))))) :rule-classes nil))
(local (defthm ash-up (implies (and (natp a) (natp k)) (equal (ash a k) (* a (expt 2 k)))) :hints (("Goal" :in-theory (enable ash)))))
(local (defthm one-side (implies (and (natp a) (natp b) (natp lo) (natp hi) (<= lo a) (< a hi)) (and (<= (* b lo) (* a b)) (<= (* a b) (* b hi)))) :rule-classes nil
  :hints (("Goal" :use ((:instance mono (a lo) (b b) (c a) (d b)) (:instance mono (a a) (b b) (c hi) (d b)))))))
(local (defthm comm (equal (* a b) (* b a)) :rule-classes nil))
(defthm prod-ok-product
  (implies (stdfmt f) (prod-ok (* (isig x f) (isig y f)) x y f))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(prod-ok unsigned-byte-p integer-range-p natp posp zip))
           :use (sig-b (:instance sig-b (x y)) p-ints (:instance zero-prod (a (isig x f)) (b (isig y f))) (:instance mono-s (a (isig x f)) (b (isig y f)) (c (expt 2 (prec f)))) (:instance sq (n (prec f)))
                 (:instance natexp (n (prec f))) (:instance natexp (n (1- (prec f)))) (:instance comm (a (isig x f)) (b (isig y f)))
                 (:instance ash-up (a (isig x f)) (k (prec f))) (:instance ash-up (a (isig x f)) (k (1- (prec f)))) (:instance ash-up (a (isig y f)) (k (prec f))) (:instance ash-up (a (isig y f)) (k (1- (prec f))))
                 (:instance one-side (a (isig x f)) (b (isig y f)) (lo (expt 2 (1- (prec f)))) (hi (expt 2 (prec f))))
                 (:instance one-side (a (isig y f)) (b (isig x f)) (lo (expt 2 (1- (prec f)))) (hi (expt 2 (prec f))))))))
(local (defthm ash-prod (implies (and (natp a) (natp b) (natp k)) (equal (* (ash a k) (ash b k)) (ash (* a b) (* 2 k)))) :rule-classes nil))
(local (defthm prec-53 (implies (and (stdfmt f) (<= (prec f) 53)) (natp (- 53 (prec f)))) :rule-classes nil :hints (("Goal" :use sig-b))))
(defthm prod-in-product
  (implies (and (stdfmt f) (<= (prec f) 53) (implies (and (finp x f) (finp y f)) (equal mulp (* (mul-in x f) (mul-in y f)))))
           (equal (prod-in (* (isig x f) (isig y f)) x y f mulp) mulp))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(prod-in mul-in))
           :use (prec-53 sig-b (:instance sig-b (x y)) (:instance ash-prod (a (isig x f)) (b (isig y f)) (k (- 53 (prec f))))))))
(local (defthm mul-in-nat (implies (and (stdfmt f) (<= (prec f) 53)) (natp (mul-in x f))) :rule-classes nil :hints (("Goal" :in-theory (e/d (mul-in) (isig prec stdfmt)) :use (prec-53 sig-b (:instance natexp (n (- 53 (prec f)))))))))
(defthm add-in-product
  (implies (and (stdfmt f) (<= (prec f) 53) (implies (finp x f) (equal mulp (* (mul-in x f) (expt 2 52)))))
           (equal (add-in x f mulp) mulp))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (add-in) (mul-in finp stdfmt prec ash-up)) :use (mul-in-nat (:instance ash-up (a (mul-in x f)) (k 52))))))
(defthm unbox-codep
  (implies (or (equal f (hp)) (equal f (sp)) (equal f (dp))) (codep (unbox x f) f))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable codep unbox width bvecp hp sp dp expw sigw)
           :use ((:instance bits-bounds (x x) (i 15) (j 0)) (:instance bits-bounds (x x) (i 31) (j 0)) (:instance bits-bounds (x x) (i 63) (j 0))))))
