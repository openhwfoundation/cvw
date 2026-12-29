; rtl-div.lisp
;
; Purpose: Read the FPU from its SystemVerilog source and define a run of one divide or square root, with places to cut it
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "centaur/sv/top" :dir :system)
(include-book "centaur/sv/svtv/svtv-generalize" :dir :system)
(include-book "std/util/defconsts" :dir :system)
(local (include-book "centaur/vl/loader/top" :dir :system))
(local (include-book "oslib/ls" :dir :system))

; VL reads and elaborates the unmodified source.  Modules are looked up by name in the search path.
(defconsts (*fpu* *fpu-bad* state)
  (b* (((mv load state)
        (vl::vl-load (vl::make-vl-loadconfig
          :start-files '("../../../src/cvw.sv" "../../../src/generic/mux.sv" "fpu_div_top.sv")
          :search-path '("../../../src/fpu" "../../../src/fpu/fma" "../../../src/fpu/postproc" "../../../src/fpu/fdivsqrt"
                         "../../../src/hazard" "../../../src/generic" "../../../src/generic/flop")
          :search-exts '("sv")
          :include-dirs '("../../../config/rv64gc" "../../../config/shared"))))
       ((mv err design ?good bad)
        (vl::vl-design->sv-design "fpu_div_top" (vl::vl-loadresult->design load) (vl::make-vl-simpconfig)))
       (- (and err (raise "~@0" err))))
    (mv design (vl::vl-modulelist->names (vl::vl-design->mods bad)) state)))
; The only modules that do not elaborate are the radix-2 divider's, which this configuration does not instantiate.
; A bad module inside fpu_div_top would make fpu_div_top bad too, and that is an error above.
(assert-event (and *fpu* (subsetp-equal *fpu-bad* '("fdivsqrtstage2" "fdivsqrtfgen2" "fdivsqrtuotfc2" "fdivsqrtuslc2"))))

; Names with a number: (nm "WS" 3) is WS3.
(defun nm (s n) (declare (xargs :mode :program)) (intern-in-package-of-symbol (concatenate 'string s (coerce (explode-atom n 10) 'string)) 'div-run))
; A place where the run may be cut: v is the value there, and it replaces the signal where the bits of <v>-OVR are set.
(defun cut (sig s n)
  (declare (xargs :mode :program))
  (let ((v (nm s n))) (list sig v :cond (intern-in-package-of-symbol (concatenate 'string (symbol-name v) "-OVR") 'div-run) :output v)))
; Values between the radix-4 stages of one cycle, for reading only
(defun stage-outs (i j)
  (declare (xargs :mode :program))
  (let ((p (concatenate 'string "fpu.fdivsqrt.fdivsqrtiter.iterations[" (coerce (explode-atom i 10) 'string) "].stage.fdivsqrtstage.")))
    (cons (list (concatenate 'string p "udigit") (nm "DIG" j))
          (and (< 0 i) (list (list (concatenate 'string p "WS") (nm "WS" j)) (list (concatenate 'string p "WC") (nm "WC" j))
                             (list (concatenate 'string p "U") (nm "U" j)) (list (concatenate 'string p "UM") (nm "UM" j)))))))

; What is captured and what may be cut in Execute cycle k and the cycles after it
(defun cycles (k n)
  (declare (xargs :mode :program))
  (if (< n k) nil
    (let ((j (* 4 (- k 1))))
      (cons (list :label (nm "C" k)
                  :inputs (if (= k 0) '(("InstrD" 0 :hold t)) nil)
                  :outputs (append (list (list "FDivBusyE" (nm "BUSY" k)) (list "SetFflagsM" (nm "FLAGS" k))
                                         (list "fpu.fregfile.we4" (nm "WE" k)) (list "fpu.fregfile.wd4" (nm "WD" k)))
                                   (and (<= 1 k) (<= k 7)
                                        (append (stage-outs 0 j) (stage-outs 1 (+ 1 j)) (stage-outs 2 (+ 2 j)) (stage-outs 3 (+ 3 j)))))
                  :overrides
                  (append (and (<= 1 k) (<= k 8)
                               (list (cut "fpu.fdivsqrt.fdivsqrtfsm.state" "STATE" k) (cut "fpu.fdivsqrt.fdivsqrtfsm.step" "STEP" k)
                                     (cut "fpu.fdivsqrt.D" "D" k)))
                          (and (<= k 7)
                               (list (cut "fpu.fdivsqrt.fdivsqrtiter.WSN" "WS" (* 4 k)) (cut "fpu.fdivsqrt.fdivsqrtiter.WCN" "WC" (* 4 k))
                                     (cut "fpu.fdivsqrt.fdivsqrtiter.UMux" "U" (* 4 k)) (cut "fpu.fdivsqrt.fdivsqrtiter.UMMux" "UM" (* 4 k))))
                          (and (<= 1 k) (<= k 9)
                               (list (cut "fpu.UeM" "UE" k)))
                          (and (<= 2 k) (<= k 9)
                               (list (cut "fpu.UmM" "SIG" k) (cut "fpu.DivStickyM" "STK" k)))))
            (cycles (1+ k) n)))))

; One instruction, alone in the pipeline, from reset.  The hazard unit holds it in Execute while the divider is busy.
; Cycle C0 is its first in Execute.  The divider then works for up to seven cycles, C1 to C7, of four radix-4 digits each;
; digit j is chosen in cycle C(1 + j/4).  WSj WCj Uj UMj are the residual and the result before digit j, and DIGj is the digit.
; Those for j = 4k are the inputs of the registers at the end of cycle Ck, where the run may be cut.
; Values left out of a stage are X there, so an output that depends on one cannot match the specification.
(make-event
 `(defsvtv$ div-run
    :design *fpu*
    :cycle-phases (list (make-svtv-cyclephase :constants '(("clk" . 0)) :inputs-free t :outputs-captured t)
                        (make-svtv-cyclephase :constants '(("clk" . 1))))
    :phases
    ((:label r
      :inputs (("reset" 1) ("STATUS_FS" fs :hold t) ("FRM_REGW" frm :hold t)
               ("RdE" rde :hold t) ("RdM" rdm :hold t) ("RdW" rdw :hold t)
               ("Funct3E" f3 :hold t) ("Funct3M" f3 :hold t) ("ForwardedSrcAE" srca :hold t) ("ForwardedSrcBE" srcb :hold t)
               ("ReadDataW" readdata :hold t) ("IntDivE" 0 :hold t) ("W64E" 0 :hold t) ("InstrD" 0)))
     (:label d
      :inputs (("reset" 0 :hold t) ("InstrD" instr))
      ; The register file is cut at its read ports.
      :overrides (("fpu.fregfile.rd1" rd1) ("fpu.fregfile.rd2" rd2))
      :outputs (("IllegalFPUInstrD" illegal) ("FPUStallD" stalld)))
     ,@(cycles 0 10))
    :define-macros nil))
(def-svtv-data-export div-data)
; Cutting the run is sound: a theorem about the cut run gives one about the run itself.
(def-svtv-refinement div-run div-data)
