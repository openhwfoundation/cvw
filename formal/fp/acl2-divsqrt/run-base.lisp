; run-base.lisp
;
; Purpose: A whole run: what is claimed, and how one busy cycle leads to the next
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "finish")
(value-triple (acl2::tshell-ensure))
(local (include-book "arithmetic-5/top" :dir :system))

; The outputs of the run by cycle.  Cycle 0 is the first of the instruction in Execute.
(defun pin (s k)
  (nth k (case s (busy '(BUSY0 BUSY1 BUSY2 BUSY3 BUSY4 BUSY5 BUSY6 BUSY7 BUSY8 BUSY9 BUSY10)) (flags '(FLAGS0 FLAGS1 FLAGS2 FLAGS3 FLAGS4 FLAGS5 FLAGS6 FLAGS7 FLAGS8 FLAGS9 FLAGS10)) (we '(WE0 WE1 WE2 WE3 WE4 WE5 WE6 WE7 WE8 WE9 WE10)) (otherwise '(WD0 WD1 WD2 WD3 WD4 WD5 WD6 WD7 WD8 WD9 WD10)))))
(defund out (s k run) (svex-env-lookup (pin s k) run))
; Before cycle k the divider is busy, and nothing is written.
(defund quiet (k run) (if (zp k) t (and (equal (out 'busy (1- k) run) 1) (equal (out 'we (1- k) run) 0) (equal (out 'flags (1- k) run) 0) (quiet (1- k) run))))
; The divider stops being busy in cycle m.  The flags are raised in cycle m+1, Memory, and only there.
; The register is written in cycle m+2, Writeback, and not before.
(defund done-at (m r fl run)
  (and (quiet m run) (equal (out 'busy m run) 0) (equal (out 'we m run) 0) (equal (out 'flags m run) 0)
       (equal (out 'we (+ 1 m) run) 0) (equal (out 'flags (+ 1 m) run) fl)
       (equal (out 'flags (+ 2 m) run) 0) (equal (out 'we (+ 2 m) run) 1) (equal (out 'wd (+ 2 m) run) r)))
; done-at some cycle from lo to lo+n
(defund done-by (lo n r fl run) (if (zp n) (done-at lo r fl run) (or (done-at (+ lo n) r fl run) (done-by lo (1- n) r fl run))))

; One fdiv.fmt or fsqrt.fmt with any registers and any rounding mode that is not reserved, FS not off.
; The other inputs are arbitrary.  The last conjunct says that no signal is overridden: this is the RTL itself.
(defmacro inp (s) `(svex-env-lookup ',s env))
(defmacro the-run () '(svtv-run (div-run) env))
(defund-nx inputs-ok (op fmt rs2 rs1 rm rd env)
  (and (equal (inp instr) (instr-ds op fmt rs2 rs1 rm rd))
       (unsigned-byte-p 2 (inp fs)) (unsigned-byte-p 3 (inp frm)) (unsigned-byte-p 5 (inp rde)) (unsigned-byte-p 5 (inp rdm)) (unsigned-byte-p 5 (inp rdw)) (unsigned-byte-p 3 (inp f3))
       (unsigned-byte-p 64 (inp srca)) (unsigned-byte-p 64 (inp srcb)) (unsigned-byte-p 64 (inp rd1)) (unsigned-byte-p 64 (inp rd2)) (unsigned-byte-p 64 (inp readdata))
       (instr-ok fmt rs2 rs1 rm rd (inp fs) (inp frm))
       (svtv-override-triplemaplist-envs-match (div-run-triplemaplist) env nil)))

; The registers at the start of busy cycle k, and after t busy cycles
(defmacro sg (s k) `(svex-env-lookup ',(nm s k) (the-run)))
(defmacro the-f () '(fmtf fmt))
(defmacro the-x () '(rtl::unbox (inp rd1) (fmtf fmt)))
(defmacro the-y () '(rtl::unbox (inp rd2) (fmtf fmt)))
(defun states-1 (l) (declare (xargs :mode :program)) (if (atom l) nil (cons `(equal (sg "STATE" ,(car l)) 1) (states-1 (cdr l)))))
(defun regs-of (j) (declare (xargs :mode :program)) `((sg "WS" ,j) (sg "WC" ,j) (sg "U" ,j) (sg "UM" ,j)))
(defmacro common (op k j)
  `(and ,@(states-1 (upto (1- k))) (quiet ,k (the-run)) (rtl::regs-ok ,op ,j ,@(regs-of j) (xinit ,op (the-x) (the-f)) (sg "D" ,k)) (rtl::opnds-ok ,op (xinit ,op (the-x) (the-f)) (sg "D" ,k))
        (unsigned-byte-p 71 (sg "D" ,k)) (implies (= ,op 0) (equal (sg "D" ,k) (rtl::nsig (the-y) (the-f))))
        (equal (sg "UE" ,k) (loghead 13 (+ (expn ,op (the-x) (the-y) (the-f)) (rtl::bias (the-f)))))))
(defmacro def-preds (k)
  `(progn
     (defund-nx ,(nm "BUSY-IN-" k) (op fmt env)
       (and (<= ,k (ncyc fmt)) (equal (sg "STATE" ,k) 1) (equal (sg "STEP" ,k) (+ (+ 1 (ncyc fmt)) (- ,k))) (common op ,k ,(* 4 (1- k)))))
     (defund-nx ,(nm "ENDED-" k) (op fmt env)
       (and (<= 2 ,k) (<= ,k (ncyc fmt)) (equal (sg "STATE" ,(1+ k)) 2) (common op ,(1+ k) ,(* 4 k))
            (or (= (rtl::wval (sg "WS" ,(* 4 k)) (sg "WC" ,(* 4 k))) 0) (= ,k (ncyc fmt)))))))
(def-preds 1) (def-preds 2) (def-preds 3) (def-preds 4) (def-preds 5) (def-preds 6) (def-preds 7)

(defthm step-facts
  (implies (and (fmt-ok fmt) (posp k) (<= k (ncyc fmt)))
           (let ((s (+ (+ 1 (ncyc fmt)) (- k))))
             (and (unsigned-byte-p 4 s) (equal (loghead 4 (1- s)) (+ (+ 1 (ncyc fmt)) (- (+ 1 k)))) (iff (equal s 1) (= k (ncyc fmt))) (implies (not (= k (ncyc fmt))) (<= (+ 1 k) (ncyc fmt))) (<= 2 (ncyc fmt)))))
  :rule-classes nil
  :hints (("Goal" :in-theory (enable fmt-ok) :cases ((= k 1) (= k 2) (= k 3) (= k 4) (= k 5) (= k 6) (= k 7)))))
(defthm regs-widths
  (implies (rtl::regs-ok op j ws wc u um x d) (and (unsigned-byte-p 74 ws) (unsigned-byte-p 74 wc) (unsigned-byte-p 71 u) (unsigned-byte-p 71 um)))
  :rule-classes nil :hints (("Goal" :in-theory (enable rtl::regs-ok))))
(defthm d-widths (implies (unsigned-byte-p 71 d) (and (unsigned-byte-p 74 d) (< d (expt 2 71)))) :rule-classes nil :hints (("Goal" :in-theory (enable unsigned-byte-p))))
(defthm ue-width (unsigned-byte-p 13 (loghead 13 v)) :rule-classes nil)
(local (fgl::def-fgl-thm start-word :hyp (unsigned-byte-p 72 v) :concl (equal (rtl::wval v 0) v) :rule-classes nil))
(defthm start-regs
  (implies (rtl::opnds-ok op x d) (implies (bitp op) (rtl::regs-ok op 0 x 0 0 (expt 2 70) x d)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (enable rtl::opnds-ok rtl::regs-ok rtl::uval rtl::kk rtl::root-inv rtl::div-inv unsigned-byte-p) :use ((:instance start-word (v x))))))

; One busy cycle, over plain variables.  What the RTL lemma says of the cycle:
(defund-nx cyc-out (op j ws0 wc0 u0 um0 d ue s dig0 dig1 dig2 dig3 ws1 wc1 u1 um1 ws2 wc2 u2 um2 ws3 wc3 u3 um3 ws4 wc4 u4 um4 state1 s1 d1 ue1 busy we flags)
  (and (stage-is op j ws0 wc0 u0 um0 d dig0 ws1 wc1 u1 um1) (stage-is op (+ 1 j) ws1 wc1 u1 um1 d dig1 ws2 wc2 u2 um2)
       (stage-is op (+ 2 j) ws2 wc2 u2 um2 d dig2 ws3 wc3 u3 um3) (stage-is op (+ 3 j) ws3 wc3 u3 um3 d dig3 (lo ws4) (lo wc4) (lo u4) (lo um4))
       (equal state1 (if (or (equal s 1) (wzero ws0 wc0)) 2 1)) (equal s1 (loghead 4 (1- s))) (equal d1 d) (equal ue1 ue) (equal busy 1) (equal we 0) (equal flags 0)
       (implies (aligned op j ws0 wc0 u0 um0 d) (and (integerp ws4) (integerp wc4) (integerp u4) (integerp um4)))))
(defund-nx cyc-in (op fmt k j ws0 wc0 u0 um0 x d s)
  (and (bitp op) (fmt-ok fmt) (posp k) (<= k (ncyc fmt)) (equal j (* 4 (1- k))) (equal s (+ (+ 1 (ncyc fmt)) (- k))) (rtl::regs-ok op j ws0 wc0 u0 um0 x d) (rtl::opnds-ok op x d) (unsigned-byte-p 71 d)))
(defthm cyc-widths
  (implies (cyc-in op fmt k j ws0 wc0 u0 um0 x d s)
           (and (unsigned-byte-p 4 s) (unsigned-byte-p 74 d) (< d (expt 2 71)) (unsigned-byte-p 74 ws0) (unsigned-byte-p 74 wc0) (unsigned-byte-p 71 u0) (unsigned-byte-p 71 um0)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(cyc-in)) :use (step-facts d-widths (:instance regs-widths (ws ws0) (wc wc0) (u u0) (um um0))))))
(local (defthm k-range (implies (and (posp k) (<= k n) (<= n 7) (equal j (* 4 (1- k)))) (and (natp j) (<= j 24) (< j 28) (iff (= j 0) (= k 1)) (implies (not (= k 1)) (<= 2 k)) (equal (+ 4 j) (* 4 k)))) :rule-classes nil))
(local (defthm n7 (implies (fmt-ok fmt) (and (<= (ncyc fmt) 7) (<= 2 (ncyc fmt)))) :rule-classes nil :hints (("Goal" :in-theory (enable fmt-ok)))))
(local (defthm first-not-zero (implies (and (rtl::regs-ok op 0 ws wc u um x d) (rtl::opnds-ok op x d)) (not (= (rtl::wval ws wc) 0))) :rule-classes nil
  :hints (("Goal" :in-theory (enable rtl::regs-ok rtl::opnds-ok rtl::root-inv rtl::div-inv)))))
(local (defthm cyc-regs
  (implies (and (cyc-in op fmt k j ws0 wc0 u0 um0 x d s)
                (cyc-out op j ws0 wc0 u0 um0 d ue s dig0 dig1 dig2 dig3 ws1 wc1 u1 um1 ws2 wc2 u2 um2 ws3 wc3 u3 um3 ws4 wc4 u4 um4 state1 s1 d1 ue1 busy we flags))
           (and (rtl::regs-ok op (+ 4 j) ws4 wc4 u4 um4 x d) (implies (and (not (= j 0)) (= (rtl::wval ws0 wc0) 0)) (= (rtl::wval ws4 wc4) 0))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(cyc-in cyc-out lo-of-integer))
           :use (n7 (:instance k-range (n (ncyc fmt))) (:instance aligned-ok (ws ws0) (wc wc0) (u u0) (um um0)) four-stages)))))
(local (defthm cyc-state
  (implies (and (cyc-in op fmt k j ws0 wc0 u0 um0 x d s) (equal state1 (if (or (equal s 1) (wzero ws0 wc0)) 2 1)) (equal s1 (loghead 4 (1- s))))
           (and (equal s1 (+ (+ 1 (ncyc fmt)) (- (+ 1 k))))
                (or (and (equal state1 1) (<= (+ 1 k) (ncyc fmt)))
                    (and (equal state1 2) (<= 2 k) (<= k (ncyc fmt)) (or (= k (ncyc fmt)) (and (not (= j 0)) (= (rtl::wval ws0 wc0) 0)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(cyc-in))
           :use (n7 step-facts (:instance k-range (n (ncyc fmt))) (:instance wzero-is (rtl::ws ws0) (rtl::wc wc0)) (:instance regs-widths (ws ws0) (wc wc0) (u u0) (um um0)) (:instance first-not-zero (ws ws0) (wc wc0) (u u0) (um um0))))
          ("Goal'" :cases ((= k 1))))))
(defthm cyc-next
  (implies (and (cyc-in op fmt k j ws0 wc0 u0 um0 x d s)
                (cyc-out op j ws0 wc0 u0 um0 d ue s dig0 dig1 dig2 dig3 ws1 wc1 u1 um1 ws2 wc2 u2 um2 ws3 wc3 u3 um3 ws4 wc4 u4 um4 state1 s1 d1 ue1 busy we flags))
           (and (rtl::regs-ok op (+ 4 j) ws4 wc4 u4 um4 x d) (equal d1 d) (equal ue1 ue) (equal busy 1) (equal we 0) (equal flags 0)
                (or (and (equal state1 1) (<= (+ 1 k) (ncyc fmt)) (equal s1 (+ (+ 1 (ncyc fmt)) (- (+ 1 k)))))
                    (and (equal state1 2) (<= 2 k) (<= k (ncyc fmt)) (or (= (rtl::wval ws4 wc4) 0) (= k (ncyc fmt)))))))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (theory 'minimal-theory) :use (cyc-regs cyc-state (:instance (:theorem (implies (cyc-out op j ws0 wc0 u0 um0 d ue s dig0 dig1 dig2 dig3 ws1 wc1 u1 um1 ws2 wc2 u2 um2 ws3 wc3 u3 um3 ws4 wc4 u4 um4 state1 s1 d1 ue1 busy we flags)
     (and (equal state1 (if (or (equal s 1) (wzero ws0 wc0)) 2 1)) (equal s1 (loghead 4 (1- s))) (equal d1 d) (equal ue1 ue) (equal busy 1) (equal we 0) (equal flags 0)))))))
    ("Subgoal 1" :in-theory (union-theories (theory 'minimal-theory) '(cyc-out)))))
