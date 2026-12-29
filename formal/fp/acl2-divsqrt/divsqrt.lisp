; divsqrt.lisp
;
; Purpose: The theorems: fdiv and fsqrt on the FPU return what the specification says, within a known number of cycles
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "steps")
(include-book "post-h")
(include-book "post-s")
(include-book "post-d-div")
(include-book "post-d-sqrt")

(defconst *open2* (append '((:e ncyc) mv-nth car-cons cdr-cons (:e ash) (:e logxor) (:e loghead)) *open*))
(defthm mode-ok (implies (instr-ok fmt rs2 rs1 rm rd fs frm) (and (natp (rtl::eff-rm rm frm)) (<= (rtl::eff-rm rm frm) 4))) :rule-classes nil
  :hints (("Goal" :in-theory (enable instr-ok rtl::eff-rm))))
(defthm codes-ok (implies (fmt-ok fmt) (rtl::codep (rtl::unbox v (fmtf fmt)) (fmtf fmt))) :rule-classes nil
  :hints (("Goal" :in-theory (theory 'minimal-theory) :use (fmt-facts (:instance rtl::unbox-codep (rtl::x v) (rtl::f (fmtf fmt)))))))
; The last case of the specification, and the others
(defund spec-out (op x y md f) (if (= op 1) (rtl::rv-sqrt x (rtl::rv-mode md) f) (rtl::rv-div x y (rtl::rv-mode md) f)))
(local (defthm snan-nan (implies (rtl::snanp x f) (rtl::nanp x f)) :rule-classes nil :hints (("Goal" :in-theory (enable rtl::snanp)))))
(defthm spec-digits (implies (not (nodigits op x y f)) (equal (spec-out op x y md f)
    (rtl::rv-round (if (= op 1) (rtl::qsqrt (rtl::decode x f) (* 2 (rtl::prec f))) (/ (rtl::decode x f) (rtl::decode y f))) (rtl::rv-mode md) f)))
  :rule-classes nil :hints (("Goal" :in-theory (e/d (spec-out nodigits rtl::rv-div rtl::rv-sqrt) (rtl::qsqrt rtl::rv-round rtl::decode rtl::rv-mode)) :use (snan-nan (:instance snan-nan (x y))))))
(defthm spec-special (implies (nodigits op x y f) (equal (spec-out op x y md f) (special-out op x y f)))
  :rule-classes nil :hints (("Goal" :in-theory (e/d (spec-out special-out nodigits rtl::rv-div rtl::rv-sqrt) (rtl::qsqrt rtl::rv-round rtl::decode rtl::rv-mode)) :use (snan-nan (:instance snan-nan (x y))))))

(defun ds-name (op fmt s) (declare (xargs :mode :program)) (intern-in-package-of-symbol (concatenate 'string (if (= op 1) "SQRT" "DIV") s (fmt-name fmt)) 'div-run))
(defun ds-name-t (op fmt s tt) (declare (xargs :mode :program)) (intern-in-package-of-symbol (concatenate 'string (symbol-name (ds-name op fmt s)) (coerce (explode-atom tt 10) 'string)) 'div-run))
(defmacro rd-x (fmt) `(rtl::unbox (inp rd1) (fmtf ,fmt)))
(defmacro rd-y (fmt) `(rtl::unbox (inp rd2) (fmtf ,fmt)))
(defmacro the-md () '(rtl::eff-rm rm (inp frm)))
(defmacro right-at (op fmt m)
  `(done-at ,m (rtl::box (mv-nth 0 (spec-out ,op (rd-x ,fmt) (rd-y ,fmt) (the-md) (fmtf ,fmt))) (fmtf ,fmt)) (mv-nth 1 (spec-out ,op (rd-x ,fmt) (rd-y ,fmt) (the-md) (fmtf ,fmt))) (the-run)))

; After t busy cycles the digits have ended: the Execute stage lets go in cycle t+1, and the result follows.
(defmacro def-ended (op fmt tt)
  (let* ((m (1+ tt)) (m1 (+ 2 tt)) (j (* 4 tt)) (e (nm "ENDED-" tt)) (r (regs-of j))
         (hyp `(and (inputs-ok ,op ,fmt rs2 rs1 rm rd env) (not (nodigits ,op (rd-x ,fmt) (rd-y ,fmt) (fmtf ,fmt))) (,e ,op ,fmt env)))
         (dd (if (= op 0) `(rtl::nsig (rd-y ,fmt) (fmtf ,fmt)) `(sg "D" ,m)))
         (uee `(loghead 13 (+ (expn ,op (rd-x ,fmt) (rd-y ,fmt) (fmtf ,fmt)) (rtl::bias (fmtf ,fmt)))))
         (a (ds-name-t op fmt "-END-A-" tt)) (b (ds-name-t op fmt "-END-B-" tt)) (c (ds-name-t op fmt "-END-C-" tt)))
    `(progn
       (local (defthm ,a (implies ,hyp (and (equal (sg "SIG" ,m1) (mem-sig ,op ,@r)) (equal (sg "STK" ,m1) (mem-stk ,@(take 2 r))) (equal (sg "UE" ,m1) ,uee)
                                      (equal (sg "BUSY" ,m) 0) (equal (sg "WE" ,m) 0) (equal (sg "FLAGS" ,m) 0)))
         :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(inputs-ok ,e) *open2*))
                  :use (,(ds-name-t op fmt "-DONE-" m) (:instance ue-width (v (+ (expn ,op (rd-x ,fmt) (rd-y ,fmt) (fmtf ,fmt)) (rtl::bias (fmtf ,fmt)))))
                        (:instance regs-widths (op ,op) (j ,j) (x (xinit ,op (rd-x ,fmt) (fmtf ,fmt))) (d (sg "D" ,m)) ,@(bind '(ws wc u um) r)))))))
       (local (defthm ,b (implies ,hyp (let ((sig (mem-sig ,op ,@r)) (stk (mem-stk ,@(take 2 r))))
             (and (sig-ok ,op sig stk ,tt ,fmt) (ue-ok ,op ,uee (fmtf ,fmt)) (unsigned-byte-p 71 sig) (unsigned-byte-p 1 stk)
                  (equal (k-out ,op (sign-of ,op (rd-x ,fmt) (rd-y ,fmt) (fmtf ,fmt)) sig stk ,uee ,tt (the-md) (fmtf ,fmt)) (spec-out ,op (rd-x ,fmt) (rd-y ,fmt) (the-md) (fmtf ,fmt))))))
         :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(inputs-ok ,e (:e fmt-ok)) *open2*))
                  :use ((:instance spec-digits (op ,op) (x (rd-x ,fmt)) (y (rd-y ,fmt)) (md (the-md)) (f (fmtf ,fmt))) (:instance mode-ok (fmt ,fmt) (fs (inp fs)) (frm (inp frm)))
                        (:instance codes-ok (fmt ,fmt) (v (inp rd1))) (:instance codes-ok (fmt ,fmt) (v (inp rd2)))
                        (:instance ,(if (= op 1) 'root-finish 'div-finish) (fmt ,fmt) (f (fmtf ,fmt)) (x (rd-x ,fmt)) (y (rd-y ,fmt)) (md (the-md)) (tt ,tt) ,@(if (= op 1) `((dd ,dd)) nil) ,@(bind '(ws wc u um) r)))))))
       (local (defthm ,c (implies (,e ,op ,fmt env) (and ,@(states-1 (upto tt)) (equal (sg "STATE" ,m) 2) (quiet ,m (the-run)) (unsigned-byte-p 13 ,uee))) :rule-classes nil
         :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) (append '(,e) *open2*)) :use ((:instance ue-width (v (+ (expn ,op (rd-x ,fmt) (rd-y ,fmt) (fmtf ,fmt)) (rtl::bias (fmtf ,fmt))))))))))
       (defthm ,(ds-name-t op fmt "-END-" tt) (implies ,hyp (right-at ,op ,fmt ,m)) :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(inputs-ok done-at out (:e pin)) *open2*))
                  :use (,a ,b ,c ,(ds-name-t op fmt "-POST-" tt))))))))

; The first cycle
(local (defthm d-71 (and (implies (and (integerp d) (<= 0 d) (< d (expt 2 71))) (unsigned-byte-p 71 d)) (implies (and (integerp d) (equal (logtail 71 (lo d)) 0)) (unsigned-byte-p 71 d))) :rule-classes nil
  :hints (("Goal" :in-theory (enable unsigned-byte-p logtail acl2::ifloor) :use ((:instance lo-of-integer (x d)))))))
(defthm opnds-start
  (implies (and (fmt-ok fmt) (equal f (fmtf fmt)) (rtl::codep x f) (rtl::codep y f) (not (nodigits op x y f)) (bitp op) (if (= op 0) (equal d (rtl::nsig y f)) (and (integerp d) (equal (logtail 71 (lo d)) 0))))
           (and (rtl::opnds-ok op (xinit op x f) d) (unsigned-byte-p 71 d)))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :cases ((= op 0) (= op 1)) :in-theory (e/d (rtl::opnds-ok nodigits) (rtl::codep fmtf rtl::nsig rtl::rrad xinit))
           :use (fmt-facts xinit-0 rad-ok d-71 (:instance rtl::norm-is (rtl::x x) (rtl::f f)) (:instance rtl::norm-is (rtl::x y) (rtl::f f))))))
(defmacro def-begin (op fmt)
  (let ((a (ds-name op fmt "-BEGIN-A-")) (st (ds-name op fmt "-START-")) (sp (ds-name op fmt "-SPECIAL-")))
    `(progn
       (local (defthm ,a (implies (and (inputs-ok ,op ,fmt rs2 rs1 rm rd env) (not (nodigits ,op (rd-x ,fmt) (rd-y ,fmt) (fmtf ,fmt)))) (and (rtl::opnds-ok ,op (xinit ,op (rd-x ,fmt) (fmtf ,fmt)) (sg "D" 1)) (unsigned-byte-p 71 (sg "D" 1))))
         :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(inputs-ok (:e fmt-ok)) *open2*))
                  :use (,st (:instance codes-ok (fmt ,fmt) (v (inp rd1))) (:instance codes-ok (fmt ,fmt) (v (inp rd2)))
                        (:instance opnds-start (op ,op) (fmt ,fmt) (f (fmtf ,fmt)) (x (rd-x ,fmt)) (y (rd-y ,fmt)) (d (sg "D" 1))))))))
       (defthm ,(ds-name op fmt "-BEGIN-")
         (implies (inputs-ok ,op ,fmt rs2 rs1 rm rd env)
                  (and (equal (svex-env-lookup 'illegal (the-run)) 0) (equal (svex-env-lookup 'stalld (the-run)) 0)
                       (if (nodigits ,op (rd-x ,fmt) (rd-y ,fmt) (fmtf ,fmt)) (right-at ,op ,fmt 1) (busy-in-1 ,op ,fmt env))))
         :rule-classes nil
         :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '(inputs-ok quiet out (:e pin) done-at busy-in-1) *open2*))
                  :use (,a ,st ,sp (:instance spec-special (op ,op) (x (rd-x ,fmt)) (y (rd-y ,fmt)) (md (the-md)) (f (fmtf ,fmt)))
                        (:instance start-regs (op ,op) (x (xinit ,op (rd-x ,fmt) (fmtf ,fmt))) (d (sg "D" 1))))))))))
(def-begin 0 2) (def-begin 1 2) (def-begin 0 0) (def-begin 1 0) (def-begin 0 1) (def-begin 1 1)
(def-ended 0 2 2)
(def-ended 0 0 2) (def-ended 0 0 3) (def-ended 0 0 4)
(def-ended 0 1 2) (def-ended 0 1 3) (def-ended 0 1 4) (def-ended 0 1 5) (def-ended 0 1 6) (def-ended 0 1 7)
(def-ended 1 2 2)
(def-ended 1 0 2) (def-ended 1 0 3) (def-ended 1 0 4)
(def-ended 1 1 2) (def-ended 1 1 3) (def-ended 1 1 4) (def-ended 1 1 5) (def-ended 1 1 6) (def-ended 1 1 7)

; No format is busy for longer than its n, and the digits never end in the first cycle.
(defthm too-many
  (and (not (ended-1 op fmt env)) (implies (not (<= 3 (ncyc fmt))) (not (busy-in-3 op fmt env))) (implies (not (<= 5 (ncyc fmt))) (not (busy-in-5 op fmt env))))
  :rule-classes nil
  :hints (("Goal" :in-theory (union-theories (theory 'minimal-theory) '(ended-1 busy-in-3 busy-in-5 (:e <) (:e not))))))
(defun over-n (op fmt n) (declare (xargs :mode :program)) (if (zp n) nil (append (over-n op fmt (1- n)) (list `(:instance ,(op-name op "-STEP-" n) (fmt ,fmt))))))
(defun over-end (op fmt n) (declare (xargs :mode :program)) (if (< n 2) nil (append (over-end op fmt (1- n)) (list (ds-name-t op fmt "-END-" n)))))

(local (defthm by-0 (equal (done-by 3 0 r fl run) (done-at 3 r fl run)) :hints (("Goal" :expand ((:free (n) (done-by 3 n r fl run)))))))
(local (defthm by-2 (equal (done-by 3 2 r fl run) (or (done-at 5 r fl run) (done-at 4 r fl run) (done-at 3 r fl run))) :hints (("Goal" :expand ((:free (n) (done-by 3 n r fl run)))))))
(local (defthm by-5 (equal (done-by 3 5 r fl run) (or (done-at 8 r fl run) (done-at 7 r fl run) (done-at 6 r fl run) (done-at 5 r fl run) (done-at 4 r fl run) (done-at 3 r fl run)))
  :hints (("Goal" :expand ((:free (n) (done-by 3 n r fl run)))))))

; The claim, for the operand codes x and y read from the registers (an improperly boxed one reads as NaN).
; Special operands take one busy cycle.  Others take from 3 to n+1, where n is 2, 4 or 7 for half, single and double;
; fewer than n+1 only if the residual reached zero early.  Whatever the number, the result and flags are those of the specification.
(defmacro def-correct (name op fmt n)
  `(defthm ,name
     (implies (inputs-ok ,op ,fmt rs2 rs1 rm rd env)
              (let* ((run (svtv-run (div-run) env)) (f (fmtf ,fmt)) (x (rtl::unbox (svex-env-lookup 'rd1 env) f)) (y (rtl::unbox (svex-env-lookup 'rd2 env) f))
                     (mode (rtl::rv-mode (rtl::eff-rm rm (svex-env-lookup 'frm env)))))
                (declare (ignorable y))
                (mv-let (r fl) ,(if (= op 1) '(rtl::rv-sqrt x mode f) '(rtl::rv-div x y mode f))
                  (and (equal (svex-env-lookup 'illegal run) 0) (equal (svex-env-lookup 'stalld run) 0)
                       (if (nodigits ,op x y f) (done-at 1 (rtl::box r f) fl run)
                         (done-by 3 ,(- n 2) (rtl::box r f) fl run))))))
     :rule-classes nil
     :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (append '((:e fmt-ok) (:e ncyc) spec-out by-0 by-2 by-5) *open*))
              :use (,(ds-name op fmt "-BEGIN-") ,@(over-n op fmt n) ,@(over-end op fmt n) (:instance too-many (op ,op) (fmt ,fmt)))))))
(def-correct fdiv-h-correct 0 2 2)
(def-correct fsqrt-h-correct 1 2 2)
(def-correct fdiv-s-correct 0 0 4)
(def-correct fsqrt-s-correct 1 0 4)
(def-correct fdiv-d-correct 0 1 7)
(def-correct fsqrt-d-correct 1 1 7)
