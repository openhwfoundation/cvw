; keeps.lisp
;
; Purpose: A radix-4 stage keeps the invariant of the divider registers, at every digit position
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "stage")
(value-triple (acl2::tshell-ensure))
(local (include-book "arithmetic-5/top" :dir :system))

(local (defthm q-cases (implies (and (integerp q) (<= -2 q) (<= q 2)) (or (= q -2) (= q -1) (= q 0) (= q 1) (= q 2))) :rule-classes nil))
(local (defthm times-is (implies (and (integerp q) (<= -2 q) (<= q 2) (integerp x)) (and (equal (times q x) (* q x)) (equal (sq q x) (* q q x)))) :rule-classes nil
  :hints (("Goal" :in-theory (enable times sq) :use q-cases))))
(local (defthm sbp3 (implies (and (integerp q) (<= -2 q) (<= q 2)) (signed-byte-p 3 q)) :rule-classes nil :hints (("Goal" :use q-cases))))
(local (fgl::def-fgl-thm wrap-res :hyp (and (signed-byte-p 76 v) (< (* -8 (one)) v) (< v (* 8 (one)))) :concl (equal (acl2::logext 74 v) v) :rule-classes nil))
(local (fgl::def-fgl-thm wrap-u :hyp (and (unsigned-byte-p 72 v) (< 0 v) (<= v (* 2 (one))))
  :concl (and (equal (uval 1 (acl2::loghead 71 v)) v) (unsigned-byte-p 71 (acl2::loghead 71 v))) :rule-classes nil))
(local (fgl::def-fgl-thm wrap-u-in :hyp (and (unsigned-byte-p 71 u) (signed-byte-p 74 y))
  :concl (equal (acl2::loghead 71 (+ u y)) (acl2::loghead 71 (+ (uval 1 u) y))) :rule-classes nil))
(local (defthm sbp76 (implies (and (integerp v) (< (* -8 (one)) v) (< v (* 8 (one)))) (signed-byte-p 76 v)) :rule-classes nil :hints (("Goal" :in-theory (enable signed-byte-p)))))
(local (defthm ubp72 (implies (and (integerp v) (< 0 v) (<= v (* 2 (one)))) (unsigned-byte-p 72 v)) :rule-classes nil :hints (("Goal" :in-theory (enable unsigned-byte-p)))))
(local (defthm sbp74 (implies (and (integerp q) (<= -2 q) (<= q 2) (integerp k) (<= 0 k) (<= k (one))) (signed-byte-p 74 (* q k))) :rule-classes nil :hints (("Goal" :in-theory (enable signed-byte-p) :use q-cases))))
(local (defthm uval-any (implies (and (not (= j 0))) (equal (uval j u) (uval 1 u))) :rule-classes nil :hints (("Goal" :in-theory (enable uval)))))
; what the invariant says about sizes
(local (defthm small-div (implies (and (natp j) (div-inv j s q x d) (integerp d) (integerp x) (<= (one) x) (<= (one) d) (< d (* 2 (one)))) (and (integerp s) (< (* -6 (one)) s) (< s (* 6 (one))) (integerp q) (implies (not (= j 0)) (and (< 0 q) (<= q (* 2 (one)))))))
  :rule-classes nil :hints (("Goal" :in-theory (enable div-inv)))))
(local (defthm small-root (implies (and (natp j) (<= j 28) (root-inv j s q x) (integerp x) (< x (one)) (<= (/ (one) 4) x))
     (and (integerp s) (<= (* -6 (one)) s) (< s (* 8 (one))) (integerp q) (implies (not (= j 0)) (and (<= (/ (one) 2) q) (<= q (one)) (< 0 q) (<= q (* 2 (one)))))))
  :rule-classes nil :hints (("Goal" :in-theory (enable root-inv) :use ((:instance kk-step (j (1- j))))))))
(local (defthm uval-root (implies (and (<= (/ (one) 2) (uval j u)) (<= (uval j u) (one))) (equal (uval j u) u)) :rule-classes nil :hints (("Goal" :in-theory (enable uval)))))
(local (defthm uval-0 (equal (uval 0 u) u) :rule-classes nil :hints (("Goal" :in-theory (enable uval)))))
(local (defthm k-ok (implies (and (natp j) (< j 28)) (and (unsigned-byte-p 71 (kk j)) (integerp (kk j)) (<= 0 (kk j)) (<= (kk j) (one)) (equal (* 4 (kk (+ 1 j))) (kk j)))) :rule-classes nil
  :hints (("Goal" :in-theory (enable unsigned-byte-p) :use kk-step))))
(local (defthm word-types (and (implies (unsigned-byte-p 74 a) (integerp a)) (implies (unsigned-byte-p 71 a) (and (integerp a) (<= 0 a) (< a (* 2 (one)))))
   (implies (and (integerp a) (<= 0 a) (< a (* 2 (one)))) (unsigned-byte-p 71 a))) :rule-classes nil :hints (("Goal" :in-theory (enable unsigned-byte-p)))))

; widths of the outputs
(local (defthm csa-widths (and (unsigned-byte-p 74 (csa-s a b c)) (unsigned-byte-p 74 (csa-c a b c cin)) (unsigned-byte-p 74 (addend op q k u d)) (unsigned-byte-p 1 (carry-in op q)))
  :rule-classes nil :hints (("Goal" :in-theory (enable csa-s csa-c addend carry-in)))))

; The new residual
(local (defthm next-res
  (implies (and (natp j) (< j 28) (bitp op) (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (unsigned-byte-p 71 u) (implies (= op 0) (unsigned-byte-p 71 d)) (integerp q) (<= -2 q) (<= q 2)
                (equal v (* 4 (- (wval ws wc) (if (= op 1) (+ (* 2 q u) (* q q (kk j))) (* q d))))) (integerp (wval ws wc)) (< (* -8 (one)) v) (< v (* 8 (one))))
           (equal (wval (csa-s ws wc (addend op q (kk j) u d)) (csa-c ws wc (addend op q (kk j) u d) (carry-in op q))) v))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable acl2::logext signed-byte-p unsigned-byte-p)
           :use (k-ok sbp3 (:instance csa-widths (k (kk j))) (:instance csa-sum (a ws) (b wc) (c (addend op q (kk j) u d)) (cin (carry-in op q)))
                 addend-div (:instance addend-div (k (kk j))) (:instance addend-root (k (kk j))) (:instance times-is (x u)) (:instance times-is (x d)) (:instance times-is (x (kk j)))
                 (:instance word-types (a u)) (:instance word-types (a d)) wrap-res sbp76)))))

; The new result
(local (defthm next-u
  (implies (and (natp j) (< j 28) (unsigned-byte-p 71 u) (integerp q) (<= -2 q) (<= q 2) (equal v (+ (uval j u) (* q (kk j)))) (integerp v) (< 0 v) (<= v (* 2 (one))))
           (and (equal (uval (+ 1 j) (acl2::loghead 71 (+ u (times q (kk j))))) v) (unsigned-byte-p 71 (acl2::loghead 71 (+ u (times q (kk j)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable acl2::loghead signed-byte-p unsigned-byte-p)
           :use (k-ok sbp74 uval-0 uval-any (:instance k-ok) (:instance uval-any (j (+ 1 j)) (u (acl2::loghead 71 (+ u (times q (kk j)))))) (:instance sbp74 (k (kk j))) (:instance times-is (x (kk j)))
                 (:instance wrap-u-in (y (* q (kk j)))) wrap-u ubp72)))))

(local (defthm est-lo (implies (< (* -6 (one)) s) (<= (* -6 (one)) s)) :rule-classes nil))
(local (defthm wval-int (integerp (wval ws wc)) :rule-classes nil :hints (("Goal" :in-theory (enable wval)))))
(local (defthm j-facts (implies (and (natp j) (< j 28)) (and (natp (+ 1 j)) (<= (+ 1 j) 28) (integerp j) (not (= (+ 1 j) 0)) (equal (+ 1 j) (+ 1 j)) (implies (not (= j 0)) (<= 1 j)) (implies (<= 2 j) (not (= j 0))))) :rule-classes nil))
(local (defthm d-width (implies (and (integerp d) (<= (one) d) (< d (* 2 (one)))) (unsigned-byte-p 71 d)) :rule-classes nil :hints (("Goal" :in-theory (enable unsigned-byte-p)))))
(local (fgl::def-fgl-thm wrap-0 :hyp (and (unsigned-byte-p 74 ws) (<= 0 (wval ws 0))) :concl (and (equal (wval ws 0) ws)) :rule-classes nil))
(local (defthm regs-0 (implies (and (regs-ok op 0 ws wc u um x d) (opnds-ok op x d) (bitp op)) (and (= wc 0) (= ws x) (= u 0) (unsigned-byte-p 71 ws) (= (wval ws wc) x)))
  :rule-classes nil :hints (("Goal" :in-theory (e/d (regs-ok opnds-ok root-inv div-inv uval) (acl2::logext)) :use (est-first wrap-0)))))
(local (defthm sel-type-0 (and (integerp (sel 0 j a e)) (<= -2 (sel 0 j a e)) (<= (sel 0 j a e) 2)) :rule-classes nil :hints (("Goal" :use ((:instance sel-range (op 0)))))))
(local (defthm sel-type-1 (and (integerp (sel 1 j a e)) (<= -2 (sel 1 j a e)) (<= (sel 1 j a e) 2)) :rule-classes nil :hints (("Goal" :use ((:instance sel-range (op 1)))))))
(local (defthm um-next (implies (equal (* 4 b) c) (equal (acl2::loghead 71 (- u c)) (acl2::loghead 71 (- u (* 4 b))))) :rule-classes nil))
(local (defthm half-le (implies (<= (/ (one) 2) q) (< 0 q)) :rule-classes nil))
(local (defthm lh3 (and (integerp (acl2::loghead 3 x)) (<= 0 (acl2::loghead 3 x)) (< (acl2::loghead 3 x) 8)) :rule-classes nil :hints (("Goal" :in-theory (enable acl2::loghead acl2::imod acl2::ifix)))))
(local (defthm col-any (and (integerp (col op u d)) (<= 0 (col op u d)) (< (col op u d) 8)) :rule-classes nil
  :hints (("Goal" :in-theory (enable col) :use ((:instance lh3 (x (ash u -66))) (:instance lh3 (x (ash d -67))))))))

(local (defthm ls8 (and (implies (< (* -6 (one)) s) (< (* -8 (one)) s)) (implies (<= (* -6 (one)) s) (< (* -8 (one)) s)) (implies (< s (* 6 (one))) (< s (* 8 (one))))) :rule-classes nil))
(local (defthm next-0-a (implies (and (natp j) (< j 28) (regs-ok 0 j ws wc u um x d) (opnds-ok 0 x d))
     (and (div-inv j (wval ws wc) (uval j u) x d) (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (unsigned-byte-p 71 u) (integerp x) (integerp d) (<= (one) x) (< x (* 2 (one))) (<= (one) d) (< d (* 2 (one))) (unsigned-byte-p 71 d) (bitp 0)))
  :rule-classes nil :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(regs-ok opnds-ok (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e expt) (:e binary-*) (:e unary-/) (:e bitp) (:e natp) (:e <))) :use (d-width)))))
(local (defthm regs-j0-0
  (implies (and (= j 0) (natp j) (< j 28) (regs-ok 0 j ws wc u um x d) (opnds-ok 0 x d))
           (and (est-ok (est ws wc) (wval ws wc)) (dbits-ok (col 0 u d) d) (<= 8 (est ws wc))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp regs-ok opnds-ok (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e expt) (:e binary-*) (:e unary-/) (:e bitp) (:e natp) (:e <)))
           :use ((:instance regs-0 (op 0)) est-first est-is (:instance small-div (j 0) (s (wval ws wc)) (q (uval 0 u))) d-width uval-0 col-div (:instance est-lo (s (wval ws wc))))))))
(local (defthm regs-j1-0
  (implies (and (not (= j 0)) (natp j) (< j 28) (regs-ok 0 j ws wc u um x d) (opnds-ok 0 x d))
           (and (est-ok (est ws wc) (wval ws wc)) (dbits-ok (col 0 u d) d)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp regs-ok opnds-ok (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e expt) (:e binary-*) (:e unary-/) (:e bitp) (:e natp) (:e <)))
           :use (j-facts est-is (:instance small-div (s (wval ws wc)) (q (uval j u))) d-width col-div (:instance est-lo (s (wval ws wc))))))))
(local (defthm next-0
  (implies (and (natp j) (< j 28) (regs-ok 0 j ws wc u um x d) (opnds-ok 0 x d))
           (and (div-inv (+ 1 j) (* 4 (- (wval ws wc) (* (sel 0 j (col 0 u d) (est ws wc)) d))) (+ (uval j u) (* (sel 0 j (col 0 u d) (est ws wc)) (kk j))) x d) (integerp (* 4 (- (wval ws wc) (* (sel 0 j (col 0 u d) (est ws wc)) d)))) (< (* -8 (one)) (* 4 (- (wval ws wc) (* (sel 0 j (col 0 u d) (est ws wc)) d)))) (< (* 4 (- (wval ws wc) (* (sel 0 j (col 0 u d) (est ws wc)) d))) (* 8 (one)))
                (integerp (+ (uval j u) (* (sel 0 j (col 0 u d) (est ws wc)) (kk j)))) (< 0 (+ (uval j u) (* (sel 0 j (col 0 u d) (est ws wc)) (kk j)))) (<= (+ (uval j u) (* (sel 0 j (col 0 u d) (est ws wc)) (kk j))) (* 2 (one))) ))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (j-facts regs-j0-0 regs-j1-0 next-0-a (:instance ls8 (s (* 4 (- (wval ws wc) (* (sel 0 j (col 0 u d) (est ws wc)) d)))))
                 (:instance div-step (s (wval ws wc)) (q (uval j u)) (e (est ws wc)) (a (col 0 u d)))
                 (:instance small-div (j (+ 1 j)) (s (* 4 (- (wval ws wc) (* (sel 0 j (col 0 u d) (est ws wc)) d)))) (q (+ (uval j u) (* (sel 0 j (col 0 u d) (est ws wc)) (kk j))))))))))
(defthm keeps-0
  (implies (and (natp j) (< j 28) (regs-ok 0 j ws wc u um x d) (opnds-ok 0 x d))
           (mv-let (q ws1 wc1 u1 um1) (stage 0 j ws wc u d) (declare (ignore q)) (regs-ok 0 (+ 1 j) ws1 wc1 u1 um1 x d)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t
    :in-theory (union-theories (theory 'minimal-theory) '(regs-ok stage mv-nth car-cons cdr-cons zp (:e zp) (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e bitp)))
    :use (j-facts wval-int next-0 next-0-a k-ok (:instance sel-type-0 (a (col 0 u d)) (e (est ws wc)))
          (:instance next-res (op 0) (q (sel 0 j (col 0 u d) (est ws wc))) (v (* 4 (- (wval ws wc) (* (sel 0 j (col 0 u d) (est ws wc)) d))))) (:instance next-u (q (sel 0 j (col 0 u d) (est ws wc))) (v (+ (uval j u) (* (sel 0 j (col 0 u d) (est ws wc)) (kk j)))))
          (:instance csa-widths (op 0) (k (kk j)) (q (sel 0 j (col 0 u d) (est ws wc))) (a ws) (b wc) (c (addend 0 (sel 0 j (col 0 u d) (est ws wc)) (kk j) u d)) (cin (carry-in 0 (sel 0 j (col 0 u d) (est ws wc)))))
          (:instance um-next (b (kk (+ 1 j))) (c (kk j)) (u (acl2::loghead 71 (+ u (times (sel 0 j (col 0 u d) (est ws wc)) (kk j))))))))))
(local (defthm next-1-a (implies (and (natp j) (< j 28) (regs-ok 1 j ws wc u um x d) (opnds-ok 1 x d))
     (and (root-inv j (wval ws wc) (uval j u) x) (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (unsigned-byte-p 71 u) (integerp x) (<= (/ (one) 4) x) (< x (one)) (bitp 1)))
  :rule-classes nil :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(regs-ok opnds-ok (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e expt) (:e binary-*) (:e unary-/) (:e bitp) (:e natp) (:e <))) :use (d-width)))))
(local (defthm regs-j0-1
  (implies (and (= j 0) (natp j) (< j 28) (regs-ok 1 j ws wc u um x d) (opnds-ok 1 x d))
           (and (est-ok (est ws wc) (wval ws wc)) (natp (col 1 u d)) (< (col 1 u d) 8) (<= 0 (est ws wc)) (< (est ws wc) 8) (equal (uval j u) u)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp regs-ok opnds-ok (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e expt) (:e binary-*) (:e unary-/) (:e bitp) (:e natp) (:e <)))
           :use ((:instance regs-0 (op 1)) est-first est-is (:instance small-root (j 0) (s (wval ws wc)) (q (uval 0 u))) d-width uval-0 (:instance col-any (op 1)) (:instance est-lo (s (wval ws wc))))))))
(local (defthm regs-j1-1
  (implies (and (not (= j 0)) (natp j) (< j 28) (regs-ok 1 j ws wc u um x d) (opnds-ok 1 x d))
           (and (est-ok (est ws wc) (wval ws wc)) (natp (col 1 u d)) (< (col 1 u d) 8) (qbits-ok (col 1 u d) (uval j u)) (equal (uval j u) u)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(natp regs-ok opnds-ok (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e expt) (:e binary-*) (:e unary-/) (:e bitp) (:e natp) (:e <)))
           :use (j-facts est-is (:instance small-root (s (wval ws wc)) (q (uval j u))) d-width (:instance col-any (op 1)) col-root uval-root (:instance est-lo (s (wval ws wc))))))))
(local (defthm next-1
  (implies (and (natp j) (< j 28) (regs-ok 1 j ws wc u um x d) (opnds-ok 1 x d))
           (and (root-inv (+ 1 j) (* 4 (- (wval ws wc) (+ (* 2 (sel 1 j (col 1 u d) (est ws wc)) (uval j u)) (* (sel 1 j (col 1 u d) (est ws wc)) (sel 1 j (col 1 u d) (est ws wc)) (kk j))))) (+ (uval j u) (* (sel 1 j (col 1 u d) (est ws wc)) (kk j))) x) (integerp (* 4 (- (wval ws wc) (+ (* 2 (sel 1 j (col 1 u d) (est ws wc)) (uval j u)) (* (sel 1 j (col 1 u d) (est ws wc)) (sel 1 j (col 1 u d) (est ws wc)) (kk j)))))) (< (* -8 (one)) (* 4 (- (wval ws wc) (+ (* 2 (sel 1 j (col 1 u d) (est ws wc)) (uval j u)) (* (sel 1 j (col 1 u d) (est ws wc)) (sel 1 j (col 1 u d) (est ws wc)) (kk j)))))) (< (* 4 (- (wval ws wc) (+ (* 2 (sel 1 j (col 1 u d) (est ws wc)) (uval j u)) (* (sel 1 j (col 1 u d) (est ws wc)) (sel 1 j (col 1 u d) (est ws wc)) (kk j))))) (* 8 (one)))
                (integerp (+ (uval j u) (* (sel 1 j (col 1 u d) (est ws wc)) (kk j)))) (< 0 (+ (uval j u) (* (sel 1 j (col 1 u d) (est ws wc)) (kk j)))) (<= (+ (uval j u) (* (sel 1 j (col 1 u d) (est ws wc)) (kk j))) (* 2 (one))) (equal (uval j u) u)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (j-facts regs-j0-1 regs-j1-1 next-1-a (:instance ls8 (s (* 4 (- (wval ws wc) (+ (* 2 (sel 1 j (col 1 u d) (est ws wc)) (uval j u)) (* (sel 1 j (col 1 u d) (est ws wc)) (sel 1 j (col 1 u d) (est ws wc)) (kk j)))))))
                 (:instance root-step (s (wval ws wc)) (q (uval j u)) (e (est ws wc)) (a (col 1 u d)))
                 (:instance small-root (j (+ 1 j)) (s (* 4 (- (wval ws wc) (+ (* 2 (sel 1 j (col 1 u d) (est ws wc)) (uval j u)) (* (sel 1 j (col 1 u d) (est ws wc)) (sel 1 j (col 1 u d) (est ws wc)) (kk j)))))) (q (+ (uval j u) (* (sel 1 j (col 1 u d) (est ws wc)) (kk j))))))))))
(defthm keeps-1
  (implies (and (natp j) (< j 28) (regs-ok 1 j ws wc u um x d) (opnds-ok 1 x d))
           (mv-let (q ws1 wc1 u1 um1) (stage 1 j ws wc u d) (declare (ignore q)) (regs-ok 1 (+ 1 j) ws1 wc1 u1 um1 x d)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t
    :in-theory (union-theories (theory 'minimal-theory) '(regs-ok stage mv-nth car-cons cdr-cons zp (:e zp) (:e binary-+) (:e unary--) (:e =) (:e equal) (:e not) (:e bitp)))
    :use (j-facts wval-int next-1 next-1-a k-ok (:instance sel-type-1 (a (col 1 u d)) (e (est ws wc)))
          (:instance next-res (op 1) (q (sel 1 j (col 1 u d) (est ws wc))) (v (* 4 (- (wval ws wc) (+ (* 2 (sel 1 j (col 1 u d) (est ws wc)) (uval j u)) (* (sel 1 j (col 1 u d) (est ws wc)) (sel 1 j (col 1 u d) (est ws wc)) (kk j))))))) (:instance next-u (q (sel 1 j (col 1 u d) (est ws wc))) (v (+ (uval j u) (* (sel 1 j (col 1 u d) (est ws wc)) (kk j)))))
          (:instance csa-widths (op 1) (k (kk j)) (q (sel 1 j (col 1 u d) (est ws wc))) (a ws) (b wc) (c (addend 1 (sel 1 j (col 1 u d) (est ws wc)) (kk j) u d)) (cin (carry-in 1 (sel 1 j (col 1 u d) (est ws wc)))))
          (:instance um-next (b (kk (+ 1 j))) (c (kk j)) (u (acl2::loghead 71 (+ u (times (sel 1 j (col 1 u d) (est ws wc)) (kk j))))))))))

(local (defthm uval-int (implies (unsigned-byte-p 71 u) (integerp (uval j u))) :rule-classes nil :hints (("Goal" :in-theory (enable uval)))))
(local (defthm dbits-nat (implies (dbits-ok a d) (and (natp a) (< a 8))) :rule-classes nil :hints (("Goal" :in-theory (enable dbits-ok)))))
(local (defthm zero-arith (implies (and (natp j) (not (= j 0)) (integerp (kk j)) (integerp (uval j u)))
     (and (<= 1 j) (integerp 0) (equal 0 (* 4 (- 0 (+ (* 2 0 u) (* 0 0 (kk j)))))) (equal 0 (* 4 (- 0 (* 0 d)))) (equal (uval j u) (+ (uval j u) (* 0 (kk j))))
          (= (uval j u) (+ (uval j u) (* 0 (kk j)))) (equal (+ (uval j u) 0) (uval j u)))) :rule-classes nil))
; Once the residual is zero it stays zero and the result does not change, so the divider may stop early.
(defthm exact-stays
  (implies (and (bitp op) (natp j) (not (= j 0)) (< j 28) (regs-ok op j ws wc u um x d) (opnds-ok op x d) (= (wval ws wc) 0))
           (mv-let (q ws1 wc1 u1 um1) (stage op j ws wc u d) (declare (ignore q um1)) (and (= (wval ws1 wc1) 0) (= (uval (+ 1 j) u1) (uval j u)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= op 0) (= op 1)))
          ("Subgoal 2" :in-theory (union-theories (theory 'minimal-theory) '(stage mv-nth car-cons cdr-cons zp (:e zp) (:e binary-+) (:e unary--) (:e =) (:e equal) (:e bitp) (:e binary-*) (:e natp) (:e integerp) (:e <) (:e expt)))
           :use (zero-arith k-ok next-0-a next-0 regs-j1-0 (:instance sel-signs (op 0) (a (col 0 u d)) (e (est ws wc)) (s (wval ws wc))) (:instance dbits-nat (a (col 0 u d))) uval-int
             (:instance next-res (op 0) (q 0) (v 0)) (:instance next-u (q 0) (v (uval j u)))))
          ("Subgoal 1" :in-theory (union-theories (theory 'minimal-theory) '(stage mv-nth car-cons cdr-cons zp (:e zp) (:e binary-+) (:e unary--) (:e =) (:e equal) (:e bitp) (:e binary-*) (:e natp) (:e integerp) (:e <) (:e expt)))
           :use (zero-arith k-ok next-1-a next-1 regs-j1-1 (:instance sel-signs (op 1) (a (col 1 u d)) (e (est ws wc)) (s (wval ws wc))) uval-int
             (:instance next-res (op 1) (q 0) (v 0)) (:instance next-u (q 0) (v (uval j u)))))))
