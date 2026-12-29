; step.lsp: one clock cycle of the FPU as VL and SV read it, written as an AIGER file
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
; Needs *fpu* (the design in the ACL2 proofs) and *signals* (signals.py).  acl2.sh runs it.
; Each output bit gives two AIGs, the upper and the lower half of SV's 4-valued bit: 1 = (1 1), 0 = (0 0), X = (1 0), Z = (0 1).

(defttag reading)
(include-book "centaur/aignet/aiger" :dir :system)

(defun of-kind (kinds sigs)
  (cond ((atom sigs) nil)
        ((member-equal (caar sigs) kinds) (cons (car sigs) (of-kind kinds (cdr sigs))))
        (t (of-kind kinds (cdr sigs)))))
; Variables: IN<name> for an input, a cut net or the state before the cycle; OUT<name> for an output, a net or the state after it.
(defun var-of (pre name) (declare (xargs :mode :program)) (intern-in-package-of-symbol (concatenate 'string pre name) 'svtv-run))
(defun pairs (pre sigs more) (declare (xargs :mode :program))
  (if (atom sigs) nil (cons (list* (cadar sigs) (var-of pre (cadar sigs)) more) (pairs pre (cdr sigs) more))))

; The FPU.  load: the registers get any value.  low: they hold it, the inputs and the cut nets have any value, and the outputs are read.
; high: the next state.  The registers are loaded one phase early because SV shows an overridden net as it would be without the override.
; In phase load, inputs and cut nets have other variables, PRE<name>, and in phase high the inputs have POST<name>.  write-step fails if
; one of these is in a result.  So a cycle depends on the registers, and on the inputs and cut nets while the clock is low, and on nothing else.
; The register file (:falling t): it is written when the clock falls, and read at any time.
(defun phases (falling) (declare (xargs :mode :program))
  (b* ((ins (of-kind '("in") *signals*)) (cut (of-kind '("cut" "stage") *signals*))
       (outs (of-kind '("stage" "out" "probe") *signals*)) (regs (of-kind '("reg") *signals*)))
    (if falling
        `((:label high :inputs (("clk" 1) ,@(pairs "IN " ins nil)) :overrides ,(pairs "IN " regs nil) :outputs ,(pairs "OUT " outs nil))
          (:label low :inputs (("clk" 0) ,@(pairs "POST " ins nil)) :outputs ,(pairs "OUT " regs nil)))
      `((:label load :inputs (("clk" 1) ,@(pairs "PRE " ins nil)) :overrides (,@(pairs "IN " regs nil) ,@(pairs "PRE " cut nil)))
        (:label low :inputs (("clk" 0) ,@(pairs "IN " ins nil)) :overrides ,(pairs "IN " cut nil) :outputs ,(pairs "OUT " outs nil))
        (:label high :inputs (("clk" 1) ,@(pairs "POST " ins nil)) :outputs ,(pairs "OUT " regs nil))))))
(make-event `(defsvtv$ one-step :design *fpu* :phases ,(phases *falling*) :define-macros nil))

(defun every-other (n k) (declare (xargs :mode :program)) (if (zp k) nil (cons n (every-other (+ 2 n) (- k 1)))))
; Every bit of every variable is any of 0, 1, X and Z: AIG variable 2k + 1 for its upper and 2k + 2 for its lower half.
(defun make-env (sigs n) (declare (xargs :mode :program))
  (if (atom sigs) nil
    (let ((w (caddar sigs)))
      (cons (cons (var-of "IN " (cadar sigs)) (make-a4vec :upper (append (every-other n w) '(nil)) :lower (append (every-other (+ 1 n) w) '(nil))))
            (make-env (cdr sigs) (+ n (* 2 w)))))))
; Bit i of a list of AIGs, whose last one is the sign, and both halves of the bits i to w - 1 of v
(defun bit-of (i x) (declare (xargs :mode :program)) (if (atom x) nil (if (or (zp i) (atom (cdr x))) (car x) (bit-of (- i 1) (cdr x)))))
(defun out-bits (i w v) (declare (xargs :mode :program))
  (if (>= i w) nil (list* (bit-of i (a4vec->upper v)) (bit-of i (a4vec->lower v)) (out-bits (+ 1 i) w v))))
(defun all-bits (sigs vecs) (declare (xargs :mode :program))
  (if (atom sigs) nil (append (out-bits 0 (caddar sigs) (car vecs)) (all-bits (cdr sigs) (cdr vecs)))))
(defun exprs-of (sigs alist) (declare (xargs :mode :program))
  (if (atom sigs) nil
    (cons (let ((x (hons-assoc-equal (var-of "OUT " (cadar sigs)) alist))) (if x (cdr x) (er hard 'exprs-of "no ~x0" (cadar sigs))))
          (exprs-of (cdr sigs) alist))))
(defun print-list (l chan state) (declare (xargs :mode :program :stobjs state))
  (if (atom l) state (b* ((state (princ$ (car l) chan state)) (state (newline chan state))) (print-list (cdr l) chan state))))

; <file>.aig and <file>.vars, which has the AIG variables in the order of the inputs of <file>.aig
(defun write-step (file state)
  (declare (xargs :mode :program :stobjs state))
  (b* ((ins (of-kind '("in" "reg" "cut" "stage") *signals*))
       (outs (of-kind '("reg" "stage" "out" "probe") *signals*))
       (exprs (exprs-of outs (svtv->outexprs (one-step))))
       (left (set-difference-equal (svexlist-collect-vars exprs) (alist-keys (make-env ins 1))))
       ((when left) (er hard 'write-step "variables that are not in the list: ~x0" left) state)
       (env (make-fast-alist (make-env ins 1)))
       (vecs (svexlist->a4vec-top exprs env (svexlist-mask-alist exprs)))
       ((mv vars state) (aignet::aiger-write (concatenate 'string file ".aig") nil (all-bits outs vecs)))
       ((mv chan state) (open-output-channel (concatenate 'string file ".vars") :character state))
       (state (print-list vars chan state))
       (state (close-output-channel chan state)))
    (prog2$ (cw "WRITTEN ~x0 signals~%" (len outs)) state)))
