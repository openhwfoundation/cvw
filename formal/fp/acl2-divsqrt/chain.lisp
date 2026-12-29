; chain.lisp
;
; Purpose: Four stages in a row, as the RTL does in one cycle, keep the invariant
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "stage-is")
(include-book "keeps")
(local (include-book "arithmetic-5/top" :dir :system))
(defconst *lits* '((:e binary-+) (:e unary--) (:e binary-*) (:e unary-/) (:e expt) (:e =) (:e equal) (:e not) (:e bitp) (:e natp) (:e integerp) (:e <) (:e rtl::kk) (:e zp) mv-nth car-cons cdr-cons zp))

; The invariant gives what the bit-level stage lemmas ask for.
(local (defthm low-zero (implies (and (integerp u) (natp n) (integerp (/ u (expt 2 n)))) (equal (loghead n u) 0)) :rule-classes nil :hints (("Goal" :in-theory (enable loghead acl2::imod)))))
(local (defthm four-k (implies (and (natp j) (not (= j 0)) (< j 28)) (and (equal (* 4 (rtl::kk j)) (expt 2 (- 72 (* 2 j)))) (natp (- 72 (* 2 j))) (integerp (/ (* 2 (rtl::one)) (expt 2 (- 72 (* 2 j))))))) :rule-classes nil
  :hints (("Goal" :in-theory (enable rtl::kk) :use ((:instance (:theorem (implies (natp n) (integerp (expt 2 n)))) (n (- (* 2 j) 1))))))))
(local (defthm wval-0 (implies (unsigned-byte-p 74 ws) (and (implies (< ws (expt 2 73)) (equal (rtl::wval ws 0) ws)) (implies (<= (expt 2 73) ws) (< (rtl::wval ws 0) 0)))) :rule-classes nil
  :hints (("Goal" :in-theory (enable rtl::wval unsigned-byte-p logext loghead acl2::imod logbitp) :use ((:instance (:theorem (implies (unsigned-byte-p 74 w) (equal (logext 74 w) (if (< w (expt 2 73)) w (- w (expt 2 74)))))) (w ws)))))))
(defthm aligned-ok
  (implies (and (bitp op) (natp j) (< j 28) (rtl::regs-ok op j ws wc u um x d) (rtl::opnds-ok op x d)) (aligned op j ws wc u um d))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (aligned rtl::regs-ok rtl::opnds-ok rtl::root-inv rtl::div-inv rtl::uval) (logext loghead))
           :use (wval-0 four-k (:instance low-zero (n (- 72 (* 2 j))))))))
(value-triple (acl2::tshell-ensure))
(fgl::def-fgl-thm wzero-is :hyp (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc)) :concl (iff (wzero ws wc) (= (rtl::wval ws wc) 0)) :rule-classes nil)

(local (defthm op-01 (implies (bitp op) (or (= op 0) (= op 1))) :rule-classes nil))
(local (defthm stage-1
  (implies (and (bitp op) (natp j) (< j 28) (rtl::regs-ok op j ws wc u um x d) (rtl::opnds-ok op x d) (stage-is op j ws wc u um d dig ws1 wc1 u1 um1))
           (and (rtl::regs-ok op (+ 1 j) ws1 wc1 u1 um1 x d) (implies (and (not (= j 0)) (= (rtl::wval ws wc) 0)) (= (rtl::wval ws1 wc1) 0))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(stage-is rtl::stage) *lits*))
           :cases ((= op 0) (= op 1)) :use (aligned-ok (:instance rtl::keeps-0 (rtl::j j) (rtl::ws ws) (rtl::wc wc) (rtl::u u) (rtl::um um) (rtl::x x) (rtl::d d)) (:instance rtl::keeps-1 (rtl::j j) (rtl::ws ws) (rtl::wc wc) (rtl::u u) (rtl::um um) (rtl::x x) (rtl::d d)) (:instance rtl::exact-stays (rtl::op op) (rtl::j j) (rtl::ws ws) (rtl::wc wc) (rtl::u u) (rtl::um um) (rtl::x x) (rtl::d d)) op-01)))))
(local (defthm j4 (implies (and (natp j) (<= j 24)) (and (< j 28) (natp (+ 1 j)) (< (+ 1 j) 28) (not (= (+ 1 j) 0)) (natp (+ 2 j)) (< (+ 2 j) 28) (not (= (+ 2 j) 0)) (natp (+ 3 j)) (< (+ 3 j) 28) (not (= (+ 3 j) 0))
   (equal (+ 1 1 j) (+ 2 j)) (equal (+ 1 2 j) (+ 3 j)) (equal (+ 1 3 j) (+ 4 j)))) :rule-classes nil))
(defthm four-stages
  (implies (and (bitp op) (natp j) (<= j 24) (rtl::regs-ok op j ws0 wc0 u0 um0 x d) (rtl::opnds-ok op x d)
                (stage-is op j ws0 wc0 u0 um0 d dig0 ws1 wc1 u1 um1) (stage-is op (+ 1 j) ws1 wc1 u1 um1 d dig1 ws2 wc2 u2 um2)
                (stage-is op (+ 2 j) ws2 wc2 u2 um2 d dig2 ws3 wc3 u3 um3) (stage-is op (+ 3 j) ws3 wc3 u3 um3 d dig3 ws4 wc4 u4 um4))
           (and (rtl::regs-ok op (+ 4 j) ws4 wc4 u4 um4 x d) (implies (and (not (= j 0)) (= (rtl::wval ws0 wc0) 0)) (= (rtl::wval ws4 wc4) 0))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory)
           :use (j4 (:instance stage-1 (ws ws0) (wc wc0) (u u0) (um um0) (dig dig0))
                 (:instance stage-1 (j (+ 1 j)) (ws ws1) (wc wc1) (u u1) (um um1) (dig dig1) (ws1 ws2) (wc1 wc2) (u1 u2) (um1 um2))
                 (:instance stage-1 (j (+ 2 j)) (ws ws2) (wc wc2) (u u2) (um um2) (dig dig2) (ws1 ws3) (wc1 wc3) (u1 u3) (um1 um3))
                 (:instance stage-1 (j (+ 3 j)) (ws ws3) (wc wc3) (u u3) (um um3) (dig dig3) (ws1 ws4) (wc1 wc4) (u1 u4) (um1 um4))))))
