; finish.lisp
;
; Purpose: From the registers after the last digit to the correctly rounded result
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "chain")
(include-book "post-base")
(local (include-book "arithmetic-5/top" :dir :system))
(value-triple (acl2::tshell-ensure))

(defund fmt-ok (fmt) (or (equal fmt 0) (equal fmt 1) (equal fmt 2)))
(defthm fmt-facts
  (implies (fmt-ok fmt)
           (let ((f (fmtf fmt)))
             (and (rtl::stdfmt f) (<= (rtl::prec f) 53) (integerp (rtl::prec f)) (integerp (rtl::bias f)) (<= (+ (rtl::prec f) 3) (* 8 (ncyc fmt))) (<= (* 4 (ncyc fmt)) (rtl::prec f)) (<= (ncyc fmt) 7) (natp (ncyc fmt)) (<= 2 (ncyc fmt))
                  (or (equal f (rtl::hp)) (equal f (rtl::sp)) (equal f (rtl::dp))) (equal (rtl::prec f) (case fmt (0 24) (1 53) (otherwise 11))) (equal (rtl::expw f) (case fmt (0 8) (1 11) (otherwise 5))) (equal (rtl::bias f) (case fmt (0 127) (1 1023) (otherwise 15))))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable fmt-ok rtl::hp rtl::sp rtl::dp (rtl::hp) (rtl::sp) (rtl::dp)) :cases ((equal fmt 0) (equal fmt 1) (equal fmt 2)))))

; Exponents stay well inside 13 bits.
(local (defthm e-le (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b))) :rule-classes nil))
(local (defthm m-lt (implies (and (rationalp a) (rationalp b) (rationalp c) (< 0 c) (< a b)) (< (* a c) (* b c))) :rule-classes nil))
(local (defthm e-add (implies (and (integerp a) (integerp b)) (equal (* (expt 2 a) (expt 2 b)) (expt 2 (+ a b)))) :rule-classes nil))
(local (defthm m-ge (implies (and (posp m) (rationalp c) (< 0 c)) (<= c (* m c))) :rule-classes nil))
(local (defthm e-pos (implies (integerp a) (and (rationalp (expt 2 a)) (< 0 (expt 2 a)))) :rule-classes nil))
(local (defthm e-7071 (and (equal (expt 2 70) 1180591620717411303424) (equal (expt 2 71) 2361183241434822606848)) :rule-classes nil))
(local (defthm ns-ints (implies (and (natp k) (posp m) (integerp p)) (and (integerp (+ 7 k)) (rationalp m) (integerp (+ p 7 k)) (iff (<= (+ p 7 k) 70) (<= (+ 7 k) (- 70 p))) (or (<= (+ 7 k) 70) (<= 71 (+ 7 k))) (or (< (- 70 p) (+ 7 k)) (<= (+ 7 k) (- 70 p))))) :rule-classes nil))
(local (defthm lt-tr (and (implies (and (< a b) (<= b c)) (< a c)) (implies (and (<= a b) (<= b c)) (<= a c))) :rule-classes nil))
(local (defthm nexp-size
  (implies (and (natp k) (posp m) (integerp p) (< m (expt 2 p)) (equal s (* m (expt 2 (+ 7 k)))) (<= (expt 2 70) s) (< s (expt 2 71)))
           (and (<= (+ 7 k) 70) (< (- 70 p) (+ 7 k))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '((:e integerp) (:e expt) (:e <)))
     :use (ns-ints (:instance e-le (a 71) (b (+ 7 k))) (:instance e-le (a (+ p 7 k)) (b 70)) (:instance e-pos (a (+ 7 k))) (:instance e-pos (a p)) (:instance m-ge (c (expt 2 (+ 7 k)))) (:instance e-add (a p) (b (+ 7 k)))
           (:instance m-lt (a m) (b (expt 2 p)) (c (expt 2 (+ 7 k)))) (:instance lt-tr (a (* m (expt 2 (+ 7 k)))) (b (expt 2 (+ p 7 k))) (c (expt 2 70))) (:instance lt-tr (a (expt 2 71)) (b (expt 2 (+ 7 k))) (c (* m (expt 2 (+ 7 k))))))))))
(local (defthm nz-isig (implies (and (rtl::stdfmt f) (rtl::codep x f) (not (rtl::zerp x f))) (posp (rtl::isig x f))) :rule-classes nil
  :hints (("Goal" :in-theory (e/d (rtl::zerp rtl::isig) (rtl::prec rtl::bias rtl::expw rtl::sigw rtl::width rtl::stdfmt)) :use ((:instance rtl::mag-facts (rtl::x x) (rtl::f f)))))))
(local (defthm bias-is (implies (and (rtl::stdfmt f) (integerp (rtl::expw f))) (equal (expt 2 (rtl::expw f)) (+ 2 (* 2 (rtl::bias f))))) :rule-classes nil :hints (("Goal" :in-theory (enable rtl::bias)))))
(local (defthm expf-top (implies (rtl::stdfmt f) (and (integerp (rtl::expf x f)) (<= 0 (rtl::expf x f)) (< (rtl::expf x f) (expt 2 (rtl::expw f))) (integerp (rtl::expw f)))) :rule-classes nil
  :hints (("Goal" :in-theory (enable rtl::expf rtl::stdfmt rtl::sigw rtl::expw rtl::prec rtl::formatp) :use ((:instance rtl::bits-bounds (rtl::x x) (rtl::i (1- (+ (rtl::expw f) (rtl::sigw f)))) (rtl::j (rtl::sigw f))))))))
(local (defthm nexp-parts
  (implies (and (rtl::stdfmt f) (<= (rtl::prec f) 53) (rtl::codep x f) (not (rtl::zerp x f)))
           (let ((k (- (rtl::iex x f) (+ 7 (rtl::nexp x f)))))
             (and (natp k) (equal (rtl::nsig x f) (* (rtl::isig x f) (expt 2 (+ 7 k)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rtl::nsig rtl::nexp) (rtl::stdfmt rtl::prec rtl::isig rtl::iex rtl::nrm rtl::codep))
           :use (nz-isig (:instance rtl::mag-facts (rtl::x x) (rtl::f f)) (:instance rtl::nrm-is (rtl::x (rtl::isig x f)) (rtl::n 6) (rtl::l 64))
             (:instance (:theorem (implies (and (integerp a) (integerp b) (<= a b)) (<= (expt 2 a) (expt 2 b)))) (a (rtl::prec f)) (b 64)))))))
(defthm nexp-range
  (implies (and (rtl::stdfmt f) (<= (rtl::prec f) 53) (rtl::codep x f) (not (rtl::zerp x f)))
           (let ((e (+ 70 (rtl::nexp x f))) (b (rtl::bias f)) (p (rtl::prec f)))
             (and (integerp (rtl::nexp x f)) (<= (- 2 (+ b p)) e) (<= e (+ 1 b)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (rtl::iex) (rtl::stdfmt rtl::prec rtl::bias rtl::expw rtl::isig rtl::codep rtl::nsig rtl::nexp))
           :use (nexp-parts nz-isig expf-top bias-is (:instance rtl::norm-is (rtl::x x) (rtl::f f)) (:instance rtl::mag-facts (rtl::x x) (rtl::f f))
             (:instance nexp-size (s (rtl::nsig x f)) (m (rtl::isig x f)) (p (rtl::prec f)) (k (- (rtl::iex x f) (+ 7 (rtl::nexp x f)))))))))

; The word that the hardware picks is the quotient or root cut to 2j-2 fraction bits.
(local (fgl::def-fgl-thm pick-neg :hyp (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc)) :concl (iff (logbitp 73 (+ ws wc)) (< (rtl::wval ws wc) 0)) :rule-classes nil))
(local (defthm lh71 (implies (and (integerp v) (<= 0 v) (< v (expt 2 71))) (equal (loghead 71 v) v)) :rule-classes nil :hints (("Goal" :in-theory (enable loghead acl2::imod)))))
(local (defthm lh71n (implies (and (integerp v) (< 0 v) (<= v (expt 2 71))) (equal (loghead 71 (- v)) (- (expt 2 71) v))) :rule-classes nil :hints (("Goal" :in-theory (enable loghead acl2::imod)))))
(local (defthm lh-lh (equal (loghead 71 (loghead 71 a)) (loghead 71 a)) :hints (("Goal" :in-theory (enable loghead acl2::imod)))))
(local (defthm ash-01 (implies (integerp v) (and (equal (ash v 0) v) (equal (ash v 1) (* 2 v)))) :rule-classes nil :hints (("Goal" :in-theory (enable ash)))))
(local (defthm u-small (implies (unsigned-byte-p 71 u) (and (integerp u) (<= 0 u) (< u (expt 2 71)))) :rule-classes nil :hints (("Goal" :in-theory (enable unsigned-byte-p)))))
(local (defthm kk-small (implies (and (natp j) (<= 2 j) (<= j 28)) (and (integerp (rtl::kk j)) (< 0 (rtl::kk j)) (<= (* 4 (rtl::kk j)) (expt 2 68)))) :rule-classes nil
  :hints (("Goal" :in-theory (enable rtl::kk) :use ((:instance e-le (a (- 72 (* 2 j))) (b 68)) (:instance (:theorem (implies (natp n) (integerp (expt 2 n)))) (n (- 70 (* 2 j)))))))))
(local (defthm pick-is
  (implies (and (bitp op) (natp j) (<= 2 j) (<= j 28) (rtl::regs-ok op j ws wc u um x d)
                (equal qf (rtl::qfin (rtl::wval ws wc) (rtl::uval j u) j)) (integerp qf) (<= 0 qf) (< qf (expt 2 (- 71 op))))
           (equal (mem-sig op ws wc u um) (* (expt 2 op) qf)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= op 0) (= op 1)) :in-theory (e/d (mem-sig rtl::qfin rtl::uval rtl::regs-ok) (loghead logbitp ash rtl::root-inv rtl::div-inv rtl::wval unsigned-byte-p))
           :use (pick-neg u-small kk-small (:instance lh71 (v u)) (:instance lh71 (v (- u (* 4 (rtl::kk j))))) (:instance lh71n (v (* 4 (rtl::kk j)))) (:instance lh71 (v (- (expt 2 71) (* 4 (rtl::kk j))))) (:instance lh71 (v (* 2 u))) (:instance lh71 (v (* 2 (- u (* 4 (rtl::kk j)))))) (:instance ash-01 (v u)) (:instance ash-01 (v (- u (* 4 (rtl::kk j))))))))))
(local (defthm stk-is (implies (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc)) (and (equal (mem-stk ws wc) (rtl::stk (rtl::wval ws wc))) (unsigned-byte-p 1 (mem-stk ws wc)) (iff (= (mem-stk ws wc) 0) (= (rtl::wval ws wc) 0)))) :rule-classes nil
  :hints (("Goal" :in-theory (enable mem-stk rtl::stk) :use wzero-is))))
(local (fgl::def-fgl-thm log13-a :hyp (signed-byte-p 13 v) :concl (equal (logext 13 (loghead 13 v)) v) :rule-classes nil))
(local (defthm log13 (implies (and (integerp v) (< -4000 v) (< v 4000)) (equal (logext 13 (loghead 13 v)) v)) :rule-classes nil
  :hints (("Goal" :in-theory (enable signed-byte-p) :use log13-a))))
(local (defthm shift-back (implies (and (integerp n) (natp c)) (and (equal (ash (* n (expt 2 c)) (- c)) n) (equal (loghead c (* n (expt 2 c))) 0) (integerp (* n (expt 2 c))))) :rule-classes nil
  :hints (("Goal" :in-theory (enable ash loghead acl2::imod)))))
(local (defthm op-xinit
  (implies (and (integerp (rtl::nexp x f)) (integerp (rtl::nsig x f)) (integerp (/ (rtl::nsig x f) 4)) (integerp (/ (rtl::nsig x f) 2)))
           (and (equal (xinit 1 x f) (rtl::rrad x f)) (equal (rtl::rhalf x f) (1+ (expn 1 x y f)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (e/d (xinit expn rtl::rrad rtl::rhalf ash logbitp) (rtl::nexp rtl::nsig))))))

(local (defthm k-out-is
  (implies (and (bitp op) (natp tt) (<= 2 tt) (<= tt 7) (posp n) (integerp e) (integerp (rtl::bias f)) (< -4000 (+ e (rtl::bias f))) (< (+ e (rtl::bias f)) 4000)
                (equal sig (* (expt 2 op) n (expt 2 (- 72 (* 8 tt))))))
           (and (equal (k-out op s sig stk (loghead 13 (+ e (rtl::bias f))) tt md f) (rtl::kround s (+ (* 2 n) stk) (+ 1 (* -8 tt) e op) md f 6))
                (equal (logext 13 (loghead 13 (+ e (rtl::bias f)))) (+ e (rtl::bias f)))
                (equal (loghead (- (+ 72 op) (* 8 tt)) sig) 0)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= op 0) (= op 1)) :in-theory (e/d (k-out) (rtl::kround rtl::bias loghead ash logext))
           :use ((:instance log13 (v (+ e (rtl::bias f)))) (:instance shift-back (c (- (+ 72 op) (* 8 tt)))))))))

(local (defthm t-facts (implies (and (natp tt) (<= 2 tt) (<= tt 7)) (and (natp (* 4 tt)) (<= 2 (* 4 tt)) (<= (* 4 tt) 28) (integerp tt) (equal (* 2 4 tt) (* 8 tt)) (equal (* 2 (* 4 tt)) (* 8 tt)) (equal (* -2 (* 4 tt)) (* -8 tt)))) :rule-classes nil))
(local (defthm regs-div (implies (and (rtl::regs-ok 0 j ws wc u um x d)) (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (rtl::div-inv j (rtl::wval ws wc) (rtl::uval j u) x d))) :rule-classes nil :hints (("Goal" :in-theory (enable rtl::regs-ok)))))
(local (defthm regs-root (implies (and (rtl::regs-ok 1 j ws wc u um x d)) (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (rtl::root-inv j (rtl::wval ws wc) (rtl::uval j u) x))) :rule-classes nil :hints (("Goal" :in-theory (enable rtl::regs-ok)))))
(local (defthm nz-ops (implies (not (nodigits op x y f)) (and (not (rtl::zerp x f)) (implies (= op 1) (not (= (rtl::sgnf x f) 1))) (implies (not (= op 1)) (not (rtl::zerp y f))))) :rule-classes nil :hints (("Goal" :in-theory (enable nodigits)))))
(local (defthm nq-1 (implies (and (posp n) (natp tt) (<= tt 7) (<= 2 tt) (<= (expt 2 (- (* 8 tt) 3)) n)) (let ((qf (* n (expt 2 (- 72 (* 8 tt)))))) (and (integerp qf) (<= (expt 2 69) qf)
     (implies (< n (expt 2 (- (* 8 tt) 1))) (< qf (expt 2 71)))))) :rule-classes nil
  :hints (("Goal" :do-not-induct t :use ((:instance m-lt (a n) (b (expt 2 (- (* 8 tt) 1))) (c (expt 2 (- 72 (* 8 tt))))) (:instance m-lt (b n) (a (expt 2 (- (* 8 tt) 3))) (c (expt 2 (- 72 (* 8 tt))))) (:instance shift-back (c (- 72 (* 8 tt)))))))))
(local (defthm nq-2 (implies (and (integerp qf) (<= (expt 2 69) qf)) (and (<= 0 qf) (<= (expt 2 70) (* 2 qf)) (integerp (* 2 qf)) (<= 0 (* 2 qf)) (implies (< qf (expt 2 70)) (< (* 2 qf) (expt 2 71))) (equal (* 1 qf) qf))) :rule-classes nil))
(local (defthm nq-3 (implies (equal qf (* n g)) (and (equal (* 1 qf) (* 1 n g)) (equal (* 2 qf) (* 2 n g)))) :rule-classes nil))
(local (defthm n-to-qf (implies (and (posp n) (natp tt) (<= tt 7) (<= 2 tt) (<= (expt 2 (- (* 8 tt) 3)) n) (equal qf (* n (expt 2 (- 72 (* 8 tt)))))) (and (integerp qf) (<= 0 qf) (<= (expt 2 69) qf)
     (implies (< n (expt 2 (- (* 8 tt) 1))) (< qf (expt 2 71))) (equal qf (* 1 n (expt 2 (- 72 (* 8 tt))))) (equal (* 1 qf) qf) (equal (* 1 qf) (* 1 n (expt 2 (- 72 (* 8 tt))))) (equal (* 2 qf) (* 2 n (expt 2 (- 72 (* 8 tt)))))
     (<= (expt 2 70) (* 2 qf)) (integerp (* 2 qf)) (<= 0 (* 2 qf)) (implies (< qf (expt 2 70)) (< (* 2 qf) (expt 2 71))))) :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory) :use (nq-1 nq-2 (:instance nq-3 (g (expt 2 (- 72 (* 8 tt))))))))))
(local (defthm ubp71 (implies (and (integerp v) (<= 0 v) (< v (expt 2 71))) (unsigned-byte-p 71 v)) :rule-classes nil :hints (("Goal" :in-theory (enable unsigned-byte-p)))))
(local (defthm div-ue (implies (and (fmt-ok fmt) (rtl::codep x (fmtf fmt)) (rtl::codep y (fmtf fmt)) (not (rtl::zerp x (fmtf fmt))) (not (rtl::zerp y (fmtf fmt))))
    (let ((e (- (rtl::nexp x (fmtf fmt)) (rtl::nexp y (fmtf fmt)))) (b (rtl::bias (fmtf fmt)))) (and (integerp e) (< -2200 (+ e b)) (< (+ e b) 3200) (< -4000 (+ e b)) (< (+ e b) 4000)))) :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (disable fmtf rtl::nexp rtl::codep) :use (fmt-facts (:instance nexp-range (f (fmtf fmt))) (:instance nexp-range (x y) (f (fmtf fmt))))))))
(local (defthm le-tr7 (implies (and (<= tt n) (<= n 7)) (<= tt 7)) :rule-classes nil))
(local (defthm plus-zero (implies (and (integerp tt) (integerp e)) (and (equal (+ 1 (* -8 tt) e 0) (+ 1 (* -8 tt) e)) (equal (+ 72 0) 72))) :rule-classes nil))
(defmacro fin-hyps (op dd)
  `(and (fmt-ok fmt) (equal f (fmtf fmt)) (rtl::codep x f) (not (nodigits ,op x y f)) (natp md) (<= md 4) (natp tt) (<= 2 tt) (<= tt (ncyc fmt)) ,@(if (= op 0) '((rtl::codep y f)) nil)
        (rtl::regs-ok ,op (* 4 tt) ws wc u um (xinit ,op x f) ,dd) (or (= (rtl::wval ws wc) 0) (= tt (ncyc fmt)))))
(defmacro the-n () '(rtl::qint (rtl::wval ws wc) (rtl::uval (* 4 tt) u) (* 4 tt)))
(defmacro the-qf () '(rtl::qfin (rtl::wval ws wc) (rtl::uval (* 4 tt) u) (* 4 tt)))
(defthm xinit-0 (equal (xinit 0 x f) (rtl::nsig x f)) :rule-classes nil :hints (("Goal" :in-theory (enable xinit))))
(defconst *mt* '((:e expt) (:e binary-+) (:e =) (:e equal) (:e <) (:e bitp) (:e natp) (:e unary--) (:e not) (:e integerp) (:e binary-*)))
; link 1: size of the result as an integer.  The side conditions come in small steps, to keep the case splits few.
(defmacro basics () '(and (rtl::stdfmt f) (<= (rtl::prec f) 53) (<= tt 7) (natp (* 4 tt)) (<= 2 (* 4 tt)) (<= (* 4 tt) 28) (<= (* 4 tt) (rtl::prec f)) (integerp tt) (equal (* 2 4 tt) (* 8 tt)) (equal (* -2 4 tt) (* -8 tt))
  (or (= (rtl::wval ws wc) 0) (<= (+ (rtl::prec f) 3) (* 2 (* 4 tt))))))
(local (defthm tt-math (implies (and (natp tt) (<= 2 tt) (<= tt n) (<= n 7) (<= (* 4 n) p) (natp n) (integerp p)) (and (<= tt 7) (natp (* 4 tt)) (<= 2 (* 4 tt)) (<= (* 4 tt) 28) (<= (* 4 tt) p) (integerp tt) (equal (* 2 (* 4 tt)) (* 8 tt)) (equal (* 2 4 tt) (* 8 tt)) (equal (* -2 4 tt) (* -8 tt)))) :rule-classes nil))
(local (defthm bas-1 (implies (fmt-ok fmt) (let ((f (fmtf fmt))) (and (rtl::stdfmt f) (<= (rtl::prec f) 53) (integerp (rtl::prec f)) (integerp (rtl::bias f)) (<= (+ (rtl::prec f) 3) (* 8 (ncyc fmt))) (<= (* 4 (ncyc fmt)) (rtl::prec f)) (<= (ncyc fmt) 7) (natp (ncyc fmt))))) :rule-classes nil
  :hints (("Goal" :in-theory (theory 'minimal-theory) :use fmt-facts))))
(local (defthm bas-ok
  (implies (and (fmt-ok fmt) (equal f (fmtf fmt)) (natp tt) (<= 2 tt) (<= tt (ncyc fmt)) (or (= (rtl::wval ws wc) 0) (= tt (ncyc fmt)))) (basics))
  :rule-classes nil
  :hints (("Goal" :in-theory (theory 'minimal-theory) :use (bas-1 (:instance tt-math (n (ncyc fmt)) (p (rtl::prec f))))))))
(local (defthm norm-ok
  (implies (and (rtl::stdfmt f) (<= (rtl::prec f) 53) (rtl::codep x f) (not (rtl::zerp x f)))
           (and (integerp (rtl::nsig x f)) (<= (expt 2 70) (rtl::nsig x f)) (< (rtl::nsig x f) (* 2 (expt 2 70)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) *mt*) :use ((:instance rtl::norm-is (rtl::x x) (rtl::f f)))))))
(local (defthm div-n-1
  (implies (and (natp j) (<= 2 j) (<= j 28) (equal (* 2 j) (* 8 tt)) (rtl::regs-ok 0 j ws wc u um xx dd) (integerp xx) (<= (expt 2 70) xx) (< xx (* 2 (expt 2 70))) (integerp dd) (<= (expt 2 70) dd) (< dd (* 2 (expt 2 70))))
           (let ((n (rtl::qint (rtl::wval ws wc) (rtl::uval j u) j)))
             (and (posp n) (<= (expt 2 (- (* 8 tt) 3)) n) (< n (expt 2 (- (* 8 tt) 1))) (equal (rtl::qfin (rtl::wval ws wc) (rtl::uval j u) j) (* n (expt 2 (- 72 (* 8 tt))))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*)
     :use ((:instance regs-div (x xx) (d dd)) (:instance rtl::div-qint (rtl::j j) (rtl::s (rtl::wval ws wc)) (rtl::q (rtl::uval j u)) (rtl::x xx) (rtl::d dd)))))))
(defmacro fin-lets () '(and (rtl::codep y f) (not (rtl::zerp x f)) (not (rtl::zerp y f)) (basics)))
(local (defthm div-pre (implies (fin-hyps 0 (rtl::nsig y f)) (fin-lets)) :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*) :use (bas-ok (:instance nz-ops (op 0)))))))
(local (defthm t8 (equal (* 2 (* 4 tt)) (* 8 tt)) :rule-classes nil))
(local (defthm div-n
  (implies (fin-hyps 0 (rtl::nsig y f))
           (and (posp (the-n)) (<= (expt 2 (- (* 8 tt) 3)) (the-n)) (< (the-n) (expt 2 (- (* 8 tt) 1))) (equal (the-qf) (* (the-n) (expt 2 (- 72 (* 8 tt)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*)
     :use (div-pre))
    ("Goal'" :use (norm-ok (:instance norm-ok (x y))))
    ("Goal''" :use (xinit-0 t8 (:instance div-n-1 (j (* 4 tt)) (xx (rtl::nsig x f)) (dd (rtl::nsig y f))))))))
(local (defthm op-01 (implies (bitp op) (or (= op 0) (= op 1))) :rule-classes nil))
; link 2: the word in the Memory stage
(local (defthm sig-from-n
  (implies (and (bitp op) (posp n) (natp tt) (<= 2 tt) (<= tt 7) (<= (expt 2 (- (* 8 tt) 3)) n) (if (= op 0) (< n (expt 2 (- (* 8 tt) 1))) (< (* n (expt 2 (- 72 (* 8 tt)))) (expt 2 70)))
                (equal (the-qf) (* n (expt 2 (- 72 (* 8 tt))))) (rtl::regs-ok op (* 4 tt) ws wc u um xx dd))
           (let ((sig (mem-sig op ws wc u um)))
             (and (equal sig (* (expt 2 op) n (expt 2 (- 72 (* 8 tt))))) (<= (expt 2 (+ 69 op)) sig) (unsigned-byte-p 71 sig))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*) :cases ((= op 0) (= op 1))
     :use (t-facts op-01 (:instance n-to-qf (qf (the-qf))) (:instance pick-is (j (* 4 tt)) (x xx) (d dd) (qf (the-qf))) (:instance ubp71 (v (mem-sig op ws wc u um))))))))
(local (defthm s-ok (implies (and (<= (expt 2 (+ 69 op)) sig) (= (loghead (- (+ 72 op) (* 8 tt)) sig) 0) (iff (= stk 0) (= w 0)) (or (= w 0) (= tt (ncyc fmt)))) (sig-ok op sig stk tt fmt)) :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(sig-ok))))))
(local (defthm stk-r (implies (rtl::regs-ok op j ws wc u um xx dd) (and (equal (mem-stk ws wc) (rtl::stk (rtl::wval ws wc))) (unsigned-byte-p 1 (mem-stk ws wc)) (iff (= (mem-stk ws wc) 0) (= (rtl::wval ws wc) 0)))) :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(rtl::regs-ok)) :use stk-is))))
; link 3: the rounding stage's own formula
(local (defthm div-k
  (implies (fin-hyps 0 (rtl::nsig y f))
           (let ((sig (mem-sig 0 ws wc u um)) (stk (mem-stk ws wc)) (ue (loghead 13 (+ (expn 0 x y f) (rtl::bias f)))))
             (and (sig-ok 0 sig stk tt fmt) (ue-ok 0 ue f) (unsigned-byte-p 71 sig) (unsigned-byte-p 1 stk)
                  (equal (k-out 0 (sign-of 0 x y f) sig stk ue tt md f) (rtl::kround (logxor (rtl::sgnf x f) (rtl::sgnf y f)) (+ (* 2 (the-n)) (rtl::stk (rtl::wval ws wc))) (+ 1 (* -8 tt) (- (rtl::nexp x f) (rtl::nexp y f))) md f 6)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(ue-ok sign-of expn) *mt*))
     :use (div-pre div-n bas-1))
    ("Goal'" :use (div-ue (:instance stk-r (op 0) (j (* 4 tt)) (xx (xinit 0 x f)) (dd (rtl::nsig y f))) (:instance sig-from-n (op 0) (n (the-n)) (xx (xinit 0 x f)) (dd (rtl::nsig y f)))))
    ("Goal''" :use ((:instance plus-zero (e (- (rtl::nexp x f) (rtl::nexp y f))))
       (:instance s-ok (op 0) (sig (mem-sig 0 ws wc u um)) (stk (mem-stk ws wc)) (w (rtl::wval ws wc)))
       (:instance k-out-is (op 0) (s (logxor (rtl::sgnf x f) (rtl::sgnf y f))) (n (the-n)) (sig (mem-sig 0 ws wc u um)) (stk (mem-stk ws wc)) (e (- (rtl::nexp x f) (rtl::nexp y f)))))))))
; link 4: the exact quotient, rounded
(local (defthm div-r
  (implies (fin-hyps 0 (rtl::nsig y f))
           (equal (rtl::kround (logxor (rtl::sgnf x f) (rtl::sgnf y f)) (+ (* 2 (the-n)) (rtl::stk (rtl::wval ws wc))) (+ 1 (* -8 tt) (- (rtl::nexp x f) (rtl::nexp y f))) md f 6)
                  (rtl::rv-round (/ (rtl::decode x f) (rtl::decode y f)) (rtl::rv-mode md) f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*)
     :use (div-pre))
    ("Goal'" :use (xinit-0 (:instance regs-div (j (* 4 tt)) (x (rtl::nsig x f)) (d (rtl::nsig y f)))))
    ("Goal''" :use ((:instance rtl::div-a (rtl::x x) (rtl::y y) (rtl::f f) (rtl::md md) (rtl::j (* 4 tt)) (rtl::s (rtl::wval ws wc)) (rtl::q (rtl::uval (* 4 tt) u))))))))
(defthm div-finish
  (implies (fin-hyps 0 (rtl::nsig y f))
           (let ((sig (mem-sig 0 ws wc u um)) (stk (mem-stk ws wc)) (ue (loghead 13 (+ (expn 0 x y f) (rtl::bias f)))))
             (and (sig-ok 0 sig stk tt fmt) (ue-ok 0 ue f) (unsigned-byte-p 71 sig) (unsigned-byte-p 1 stk)
                  (equal (k-out 0 (sign-of 0 x y f) sig stk ue tt md f) (rtl::rv-round (/ (rtl::decode x f) (rtl::decode y f)) (rtl::rv-mode md) f)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory) :use (div-k div-r))))

; The same four links for the square root
(defthm rad-ok
  (implies (and (rtl::stdfmt f) (<= (rtl::prec f) 53) (rtl::codep x f) (not (rtl::zerp x f)))
           (and (integerp (rtl::rrad x f)) (<= (expt 2 68) (rtl::rrad x f)) (< (rtl::rrad x f) (expt 2 70)) (integerp (rtl::rhalf x f)) (equal (xinit 1 x f) (rtl::rrad x f)) (equal (rtl::rhalf x f) (1+ (expn 1 x y f)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) *mt*) :use ((:instance rtl::norm-is (rtl::x x) (rtl::f f))))
          ("Goal'" :use (op-xinit (:instance rtl::rrad-is (rtl::x x) (rtl::f f))))))
(local (defthm root-n-1
  (implies (and (natp j) (<= 2 j) (<= j 28) (equal (* 2 j) (* 8 tt)) (rtl::regs-ok 1 j ws wc u um xx dd) (integerp xx) (<= (expt 2 68) xx) (< xx (expt 2 70)))
           (let ((n (rtl::qint (rtl::wval ws wc) (rtl::uval j u) j)))
             (and (posp n) (<= (expt 2 (- (* 8 tt) 3)) n) (< (* n (expt 2 (- 72 (* 8 tt)))) (expt 2 70)) (equal (rtl::qfin (rtl::wval ws wc) (rtl::uval j u) j) (* n (expt 2 (- 72 (* 8 tt))))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*)
     :use ((:instance regs-root (x xx) (d dd)) (:instance rtl::root-qint (rtl::j j) (rtl::s (rtl::wval ws wc)) (rtl::q (rtl::uval j u)) (rtl::x xx)))))))
(local (defthm root-pre (implies (fin-hyps 1 dd) (and (not (rtl::zerp x f)) (equal (rtl::sgnf x f) 0) (basics))) :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (cons 'bitp *mt*)) :use (bas-ok (:instance nz-ops (op 1))))
          ("Goal'" :use ((:instance rtl::mag-facts (rtl::x x) (rtl::f f)))))))
(local (defthm root-n
  (implies (fin-hyps 1 dd)
           (and (posp (the-n)) (<= (expt 2 (- (* 8 tt) 3)) (the-n)) (< (* (the-n) (expt 2 (- 72 (* 8 tt)))) (expt 2 70)) (equal (the-qf) (* (the-n) (expt 2 (- 72 (* 8 tt)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*) :use (root-pre))
    ("Goal'" :use (rad-ok))
    ("Goal''" :use (t8 (:instance root-n-1 (j (* 4 tt)) (xx (rtl::rrad x f))))))))
(local (defthm fl-half (implies (integerp e) (and (integerp (ash e -1)) (<= (* 1/2 (1- e)) (ash e -1)) (<= (ash e -1) (* 1/2 e)))) :rule-classes nil :hints (("Goal" :in-theory (enable ash)))))
(local (defthm root-ue (implies (and (fmt-ok fmt) (rtl::codep x (fmtf fmt)) (not (rtl::zerp x (fmtf fmt))))
    (let ((e (expn 1 x y (fmtf fmt))) (b (rtl::bias (fmtf fmt)))) (and (integerp e) (< 1 (+ e b)) (< (+ e b) (* 2 b)) (< -4000 (+ e b)) (< (+ e b) 4000)))) :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (expn fmt-ok) (fmtf rtl::nexp rtl::codep ash)) :use (fmt-facts (:instance fl-half (e (+ 70 (rtl::nexp x (fmtf fmt))))) (:instance nexp-range (f (fmtf fmt))))))))
(local (defthm e-shape (implies (and (integerp e) (integerp tt) (equal h (1+ e))) (equal (+ 1 (* -8 tt) e 1) (+ 1 (* -8 tt) h))) :rule-classes nil))
(local (defthm root-k
  (implies (fin-hyps 1 dd)
           (let ((sig (mem-sig 1 ws wc u um)) (stk (mem-stk ws wc)) (ue (loghead 13 (+ (expn 1 x y f) (rtl::bias f)))))
             (and (sig-ok 1 sig stk tt fmt) (ue-ok 1 ue f) (unsigned-byte-p 71 sig) (unsigned-byte-p 1 stk)
                  (equal (k-out 1 (sign-of 1 x y f) sig stk ue tt md f) (rtl::kround 0 (+ (* 2 (the-n)) (rtl::stk (rtl::wval ws wc))) (+ 1 (* -8 tt) (rtl::rhalf x f)) md f 6)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(ue-ok sign-of) *mt*))
     :use (root-pre root-n bas-1))
    ("Goal'" :use (root-ue rad-ok (:instance stk-r (op 1) (j (* 4 tt)) (xx (xinit 1 x f))) (:instance sig-from-n (op 1) (n (the-n)) (xx (xinit 1 x f)))))
    ("Goal''" :use ((:instance e-shape (e (expn 1 x y f)) (h (rtl::rhalf x f)))
       (:instance s-ok (op 1) (sig (mem-sig 1 ws wc u um)) (stk (mem-stk ws wc)) (w (rtl::wval ws wc)))
       (:instance k-out-is (op 1) (s 0) (n (the-n)) (sig (mem-sig 1 ws wc u um)) (stk (mem-stk ws wc)) (e (expn 1 x y f))))))))
(local (defthm root-r
  (implies (fin-hyps 1 dd)
           (equal (rtl::kround 0 (+ (* 2 (the-n)) (rtl::stk (rtl::wval ws wc))) (+ 1 (* -8 tt) (rtl::rhalf x f)) md f 6)
                  (rtl::rv-round (rtl::qsqrt (rtl::decode x f) (* 2 (rtl::prec f))) (rtl::rv-mode md) f)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *mt*) :use (root-pre))
    ("Goal'" :use (rad-ok (:instance regs-root (j (* 4 tt)) (x (xinit 1 x f)) (d dd))))
    ("Goal''" :use ((:instance rtl::sqrt-a (rtl::x x) (rtl::f f) (rtl::md md) (rtl::j (* 4 tt)) (rtl::s (rtl::wval ws wc)) (rtl::q (rtl::uval (* 4 tt) u))))))))
(defthm root-finish
  (implies (fin-hyps 1 dd)
           (let ((sig (mem-sig 1 ws wc u um)) (stk (mem-stk ws wc)) (ue (loghead 13 (+ (expn 1 x y f) (rtl::bias f)))))
             (and (sig-ok 1 sig stk tt fmt) (ue-ok 1 ue f) (unsigned-byte-p 71 sig) (unsigned-byte-p 1 stk)
                  (equal (k-out 1 (sign-of 1 x y f) sig stk ue tt md f) (rtl::rv-round (rtl::qsqrt (rtl::decode x f) (* 2 (rtl::prec f))) (rtl::rv-mode md) f)))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory) :use (root-k root-r))))
