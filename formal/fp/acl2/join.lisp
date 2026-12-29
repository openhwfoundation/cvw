; join.lisp
;
; Purpose: How the parts of the add, multiply and fused proofs are put together
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "RTL")
(include-book "cases")

; Joining the parts.  All that is left to assume of the multiplier is that it multiplies: mulp = mulx * muly.
(defthm eff-rm-ok (implies (inputs-ok rs1 rs2 rs3 rd fs frm rd1 rd2 rd3 srca srcb rde rdm rdw readdata mulp)
    (implies (unsigned-byte-p 3 rm) (natp (eff-rm rm frm)))) :rule-classes nil :hints (("Goal" :in-theory (enable eff-rm inputs-ok))))
(defthm bit-ok (implies (unsigned-byte-p 1 b) (bitp b)) :rule-classes nil)
(defconst *join* '((:e fmtf) (:e stdfmt) (:e prec) (:e <) (:e hp) (:e sp) (:e dp) (:e equal) (:e not) (:e expt) (:e natp) (:e bitp) (:e integerp) (:e unsigned-byte-p)))
(defmacro mul-join (name fmt inputs core)
  `(def-fpu-cor ,name :hyp (<= (eff-rm rm frm) 4) :instr (instr-r #b00010 ,fmt rs2 rs1 rm rd)
     :concl (implies (equal mulp (* mulx muly))
              (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f))) (fp-result f (rv-mul x y (rv-mode (eff-rm rm frm)) f))))
     :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *join*)
              :use (eff-rm-ok ,inputs (:instance ,core (p (* (isig (unbox rd1 (fmtf ,fmt)) (fmtf ,fmt)) (isig (unbox rd2 (fmtf ,fmt)) (fmtf ,fmt)))))
                (:instance unbox-codep (x rd1) (f (fmtf ,fmt))) (:instance unbox-codep (x rd2) (f (fmtf ,fmt)))
                (:instance prod-ok-product (x (unbox rd1 (fmtf ,fmt))) (y (unbox rd2 (fmtf ,fmt))) (f (fmtf ,fmt)))
                (:instance prod-in-product (x (unbox rd1 (fmtf ,fmt))) (y (unbox rd2 (fmtf ,fmt))) (f (fmtf ,fmt)))
                (:instance rv-mul-k (x (unbox rd1 (fmtf ,fmt))) (y (unbox rd2 (fmtf ,fmt))) (p (* (isig (unbox rd1 (fmtf ,fmt)) (fmtf ,fmt)) (isig (unbox rd2 (fmtf ,fmt)) (fmtf ,fmt)))) (md (eff-rm rm frm)) (f (fmtf ,fmt))))))))

(defthm std-ok (and (stdfmt (hp)) (stdfmt (sp)) (stdfmt (dp))) :rule-classes nil :hints (("Goal" :in-theory (enable stdfmt hp sp dp (hp) (sp) (dp) (stdfmt)))))
(defthm iex-diff
  (implies (or (equal f (hp)) (equal f (sp)) (equal f (dp)))
           (and (integerp (- (iex x f) (iex y f))) (integerp (- (iex z f) (+ (iex x f) (iex y f))))))
  :rule-classes nil :hints (("Goal" :in-theory (disable iex) :use (std-ok mag-facts (:instance mag-facts (x y)) (:instance mag-facts (x z))))))
; Does a list of cases leave nothing out?  For each kind of sum the ranges must follow one another without a gap.
(defun fits (c sub nrm) (and (consp c) (iff sub (first c)) (case (fourth c) (1 nrm) (2 (not nrm)) (otherwise t))))
(defun chain (cases sub nrm lo) ; the cases cover every d from lo on; nil is no limit
  (cond ((atom cases) nil)
        ((and (fits (car cases) sub nrm) (equal (second (car cases)) lo))
         (or (null (third (car cases)))
             (and (integerp (third (car cases))) (chain (cdr cases) sub nrm (1+ (third (car cases)))))))
        (t (chain (cdr cases) sub nrm lo))))
(defund covers (cases)
  (or (member t cases)
      (and (member 0 cases) (chain cases t t nil) (chain cases t nil nil) (chain cases nil t nil) (chain cases nil nil nil))))
(defun any-case (cases fin sub d nrm)
  (if (atom cases) nil (or (in-case (car cases) fin sub d nrm) (any-case (cdr cases) fin sub d nrm))))
(local (defthm chain-covers
  (implies (and (chain cases sub nrm lo) (integerp d) fin (or (null lo) (and (integerp lo) (<= lo d)))) (any-case cases fin sub d nrm))
  :hints (("Goal" :induct (chain cases sub nrm lo) :in-theory (enable in-case)))))
(local (defthm chain-sub (implies sub (equal (chain cases sub nrm lo) (chain cases t nrm lo))) :rule-classes nil))
(local (defthm chain-nrm (implies nrm (equal (chain cases sub nrm lo) (chain cases sub t lo))) :rule-classes nil))
(local (defthm zero-covers (implies (and (member 0 cases) (not fin)) (any-case cases fin sub d nrm)) :hints (("Goal" :in-theory (enable in-case)))))
(local (defthm t-covers (implies (member t cases) (any-case cases fin sub d nrm)) :hints (("Goal" :in-theory (enable in-case)))))
(defthm covers-ok
  (implies (and (covers cases) (integerp d)) (any-case cases fin sub d nrm))
  :rule-classes nil
  :hints (("Goal" :do-not-induct t :in-theory (e/d (covers) (chain any-case)) :cases ((and sub nrm) (and sub (not nrm)) (and (not sub) nrm))
           :use (chain-sub (:instance chain-nrm (lo nil)) (:instance chain-sub (lo nil)) (:instance chain-nrm (sub t) (lo nil))
                 (:instance chain-covers (lo nil))))))
(defun add-cases (cases f) (if (atom cases) nil (cons `(add-case ',(car cases) op rd1 rd2 ,f) (add-cases (cdr cases) f))))
(defun fma-cases (cases f) (if (atom cases) nil (cons `(fma-case ',(car cases) neg-p neg-z rd1 rd2 rd3 ,f) (fma-cases (cdr cases) f))))
(defconst *cover* '(any-case (:e covers) car-cons cdr-cons (:e car) (:e cdr) (:e atom) (:e consp) atom not))
(defmacro add-cover (name f cases)
  `(defthm ,name (or ,@(add-cases cases f)) :rule-classes nil
     :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (cons 'add-case *cover*))
              :use ((:instance iex-diff (x (unbox rd1 ,f)) (y (unbox rd2 ,f)) (f ,f))
                    (:instance covers-ok (cases ',cases) (fin (and (finp (unbox rd1 ,f) ,f) (finp (unbox rd2 ,f) ,f)))
                      (sub (not (equal (sgnf (unbox rd1 ,f) ,f) (logxor op (sgnf (unbox rd2 ,f) ,f))))) (d (- (iex (unbox rd1 ,f) ,f) (iex (unbox rd2 ,f) ,f))) (nrm t)))))))
(defmacro fma-cover (name f cases)
  `(defthm ,name (or ,@(fma-cases cases f)) :rule-classes nil
     :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (cons 'fma-case *cover*))
              :use ((:instance iex-diff (x (unbox rd1 ,f)) (y (unbox rd2 ,f)) (z (unbox rd3 ,f)) (f ,f))
                    (:instance covers-ok (cases ',cases) (fin (and (finp (unbox rd1 ,f) ,f) (finp (unbox rd2 ,f) ,f) (finp (unbox rd3 ,f) ,f)))
                      (sub (not (equal (logxor neg-p (logxor (sgnf (unbox rd1 ,f) ,f) (sgnf (unbox rd2 ,f) ,f))) (logxor neg-z (sgnf (unbox rd3 ,f) ,f)))))
                      (d (- (iex (unbox rd3 ,f) ,f) (+ (iex (unbox rd1 ,f) ,f) (iex (unbox rd2 ,f) ,f))))
                      (nrm (and (not (equal (expf (unbox rd1 ,f) ,f) 0)) (not (equal (expf (unbox rd2 ,f) ,f) 0))))))))))

; cover is a lemma that the cases leave nothing out.
(defmacro add-join (name fmt inputs cores cover)
  `(def-fpu-cor ,name :hyp (and (<= (eff-rm rm frm) 4) (unsigned-byte-p 1 op)) :instr (instr-r op ,fmt rs2 rs1 rm rd)
     :concl (implies (equal mulp (* mulx muly))
              (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f))) (fp-result f (rv-add x y op (rv-mode (eff-rm rm frm)) f))))
     :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) *join*)
              :use (eff-rm-ok (:instance bit-ok (b op)) ,inputs ,@cores ,cover
                (:instance unbox-codep (x rd1) (f (fmtf ,fmt))) (:instance unbox-codep (x rd2) (f (fmtf ,fmt)))
                (:instance add-in-product (x (unbox rd1 (fmtf ,fmt))) (f (fmtf ,fmt)))
                (:instance rv-add-k (x (unbox rd1 (fmtf ,fmt))) (y (unbox rd2 (fmtf ,fmt))) (neg-y op) (md (eff-rm rm frm)) (f (fmtf ,fmt))))))))
; The conclusion shared by the cases of a fused operation, kept closed while the cases are put together:
; with a product p that fits, the result is right.
(defconst *fma-args* '(neg-p neg-z rs1 rs2 rs3 rm rd fs frm rd1 rd2 rd3 srca srcb rde rdm rdw readdata p mulp))
(defmacro def-fma-right ()
  `(defund-nx fma-right (fmt ,@*fma-args*)
     ,(fpu-claim '(instr-r4 (fma-opc neg-p neg-z) fmt rs3 rs2 rs1 rm rd) nil
        '(let ((f (fmtf fmt))) (prod-in p (unbox rd1 f) (unbox rd2 f) f mulp))
        '(let* ((f (fmtf fmt)) (x (unbox rd1 f)) (y (unbox rd2 f)) (z (unbox rd3 f))) (fp-result f (k-fma x y z p neg-p neg-z (eff-rm rm frm) f))))))
(def-fma-right)
(defun fma-hyp (fmt case)
  (fpu-hyps `(and (<= (eff-rm rm frm) 4) (unsigned-byte-p 1 neg-p) (unsigned-byte-p 1 neg-z)
                  (let ((f (fmtf ,fmt))) (and (prod-ok p (unbox rd1 f) (unbox rd2 f) f) ,case)))))
(defun closed-name (core) (intern-in-package-of-symbol (concatenate 'string (symbol-name core) "-CLOSED") core))
(defun closed-names (cores) (if (atom cores) nil (cons (closed-name (car cores)) (closed-names (cdr cores)))))
(defun close-cores (cores cases fmt)
  (if (atom cores) nil
    (cons `(local (defthm ,(closed-name (car cores)) (implies ,(fma-hyp fmt `(fma-case ',(car cases) neg-p neg-z rd1 rd2 rd3 f)) (fma-right ,fmt ,@*fma-args*))
              :rule-classes nil :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '(fma-right (:e fmtf))) :use ,(car cores)))))
          (close-cores (cdr cores) (cdr cases) fmt))))
; cores proves the cases, in the same order; together they leave nothing out.
(defmacro fma-join (name fmt f inputs cores cases)
  `(encapsulate nil
     (local (fma-cover cover ,f ,cases))
     ,@(close-cores cores cases fmt)
     (local (defthm all-cases (implies ,(fma-hyp fmt t) (fma-right ,fmt ,@*fma-args*)) :rule-classes nil
       :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) '((:e fmtf) (:e hp) (:e sp) (:e dp) (:e equal))) :use (cover ,@(closed-names cores))))))
     (def-fpu-cor ,name :hyp (and (<= (eff-rm rm frm) 4) (unsigned-byte-p 1 neg-p) (unsigned-byte-p 1 neg-z))
       :instr (instr-r4 (fma-opc neg-p neg-z) ,fmt rs3 rs2 rs1 rm rd)
       :concl (implies (equal mulp (* mulx muly))
                (let* ((f (fmtf ,fmt)) (x (unbox rd1 f)) (y (unbox rd2 f)) (z (unbox rd3 f))) (fp-result f (rv-fma x y z neg-p neg-z (rv-mode (eff-rm rm frm)) f))))
       :hints (("Goal" :do-not-induct t :in-theory (union-theories (theory 'minimal-theory) (cons 'fma-right *join*))
                :use (eff-rm-ok (:instance bit-ok (b neg-p)) (:instance bit-ok (b neg-z)) ,inputs
                  (:instance all-cases (p (* (isig (unbox rd1 (fmtf ,fmt)) (fmtf ,fmt)) (isig (unbox rd2 (fmtf ,fmt)) (fmtf ,fmt)))))
                  (:instance unbox-codep (x rd1) (f (fmtf ,fmt))) (:instance unbox-codep (x rd2) (f (fmtf ,fmt))) (:instance unbox-codep (x rd3) (f (fmtf ,fmt)))
                  (:instance prod-ok-product (x (unbox rd1 (fmtf ,fmt))) (y (unbox rd2 (fmtf ,fmt))) (f (fmtf ,fmt)))
                  (:instance prod-in-product (x (unbox rd1 (fmtf ,fmt))) (y (unbox rd2 (fmtf ,fmt))) (f (fmtf ,fmt)))
                  (:instance rv-fma-k (x (unbox rd1 (fmtf ,fmt))) (y (unbox rd2 (fmtf ,fmt))) (z (unbox rd3 (fmtf ,fmt)))
                    (p (* (isig (unbox rd1 (fmtf ,fmt)) (fmtf ,fmt)) (isig (unbox rd2 (fmtf ,fmt)) (fmtf ,fmt)))) (md (eff-rm rm frm)) (f (fmtf ,fmt)))))))))
