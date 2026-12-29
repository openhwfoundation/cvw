; rtl.lisp
;
; Purpose: Read the FPU from its SystemVerilog source and define a run of one instruction through its pipeline
;
; Copyright (C) 2026 Harvey Mudd College & Oklahoma State University
;
; SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

(in-package "SV")
(include-book "centaur/sv/top" :dir :system)
(include-book "std/util/defconsts" :dir :system)
(local (include-book "centaur/vl/loader/top" :dir :system))
(local (include-book "oslib/ls" :dir :system))

; VL reads and elaborates the unmodified source.  Modules are looked up by name in the search path.
(defconsts (*fpu* *fpu-bad* state)
  (b* (((mv load state)
        (vl::vl-load (vl::make-vl-loadconfig
          :start-files '("../../../src/cvw.sv" "../../../src/generic/mux.sv" "fpu_top.sv")
          :search-path '("../../../src/fpu" "../../../src/fpu/fma" "../../../src/fpu/postproc" "../../../src/fpu/fdivsqrt"
                         "../../../src/generic" "../../../src/generic/flop")
          :search-exts '("sv")
          :include-dirs '("../../../config/rv64gc" "../../../config/shared"))))
       ((mv err design ?good bad)
        (vl::vl-design->sv-design "fpu_top" (vl::vl-loadresult->design load) (vl::make-vl-simpconfig)))
       (- (and err (raise "~@0" err))))
    (mv design (vl::vl-modulelist->names (vl::vl-design->mods bad)) state)))
; The only modules that do not elaborate are the radix-2 divider's, which this configuration does not instantiate.
; A bad module inside fpu_top would make fpu_top bad too, and that is an error above.
(assert-event (and *fpu* (subsetp-equal *fpu-bad* '("fdivsqrtstage2" "fdivsqrtfgen2" "fdivsqrtuotfc2" "fdivsqrtuslc2"))))

; One instruction, alone in the pipeline, from reset.  No stalls or flushes.
; Values left out of a stage are X there, so an output that depends on one cannot match the specification.
(defsvtv$ fpu-run
  :design *fpu*
  :cycle-phases (list (make-svtv-cyclephase :constants '(("clk" . 0)) :inputs-free t :outputs-captured t)
                      (make-svtv-cyclephase :constants '(("clk" . 1))))
  :phases
  ((:label r
    :inputs (("reset" 1) ("StallE" 0 :hold t) ("StallM" 0 :hold t) ("StallW" 0 :hold t)
             ("FlushE" 0 :hold t) ("FlushM" 0 :hold t) ("FlushW" 0 :hold t)
             ("STATUS_FS" fs :hold t) ("FRM_REGW" frm :hold t)
             ("RdE" rde :hold t) ("RdM" rdm :hold t) ("RdW" rdw :hold t)
             ("IntDivE" 0 :hold t) ("W64E" 0 :hold t) ("InstrD" 0)))
   (:label d
    :inputs (("reset" 0 :hold t) ("InstrD" instr))
    ; The register file is cut at its read ports,
    :overrides (("fpu.fregfile.rd1" rd1) ("fpu.fregfile.rd2" rd2) ("fpu.fregfile.rd3" rd3))
    :outputs (("IllegalFPUInstrD" illegal) ("FPUStallD" stalld)))
   (:label e
    :inputs (("InstrD" 0 :hold t) ("Funct3E" f3) ("ForwardedSrcAE" srca) ("ForwardedSrcBE" srcb))
    ; and the significand multiplier at its output.
    :overrides (("fpu.fma.mult.Pm" mulp))
    :outputs (("fpu.fma.mult.Xm" mulx) ("fpu.fma.mult.Ym" muly) ("FWriteIntE" fwriteint) ("FCvtIntE" fcvtint) ("FDivBusyE" divbusy)))
   (:label m
    :inputs (("Funct3M" f3))
    :outputs (("SetFflagsM" flags) ("FIntResM" intres) ("FRegWriteM" regwritem)))
   (:label w
    :inputs (("ReadDataW" readdata))
    :outputs (("fpu.fregfile.wd4" wd) ("fpu.fregfile.we4" we) ("FCvtIntResW" cvtint) ("FCvtIntW" fcvtintw)))))
