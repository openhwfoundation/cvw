#!/usr/bin/env bash
# mutants.sh: show that the proofs of this directory can fail.  Each mutant is one change to a scratch copy of the RTL.
# usage: mutants.sh <sail-riscv 0.17.1 checkout> <output directory> [name...]
#   PASS mutant <name>: caught by <check>: <assertion>   a run from reset breaks this assertion
#   FAIL mutant <name>: missed                           no run of BMC=8 cycles does, or a search did not finish
#   KNOWN mutant <name>                                  missed, and only the core proof can see it
#   PASS control                                         the same search finds nothing in the unchanged RTL.  Only regs and commit are run, because they
#                                                        search with an arbitrary FMA block; the other designs are those that check.sh proves
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
model=$(realpath "$1")
mkdir -p "$2"
work=$(realpath "$2")
shift 2
only=" $* "
fail=0 caught=0 total=0
export BMC=${BMC:-8} LIMIT=${LIMIT:-900}
while IFS='@' read -r name file checks expr; do
  [ -n "$name" ] || continue
  [ "$only" = "  " ] || [[ "$only" = *" $name "* ]] || continue
  total=$((total + 1))
  d=$work/$name
  rm -rf "$d"; mkdir -p "$d"; cp -r "$root/src" "$d/src"
  sed -i -E "$expr" "$d/src/$file"
  if [ "$name" != control ] && [ "$(diff "$d/src/$file" "$root/src/$file" | grep -c '^<')" != 1 ]; then echo "FAIL mutant $name: the change is not one line"; fail=1; continue; fi
  result=
  for check in $checks; do
    case $check in
      pipe[0-4]) KINDS=${check#pipe} "$here/pipe.sh" "$d/$check" "$d/src" ;;
      commit) BMC=${BMC_COMMIT:-14} "$here/commit.sh" "$d/$check" "$d/src" ;;        # a flag needs 9 cycles to get into fflags, and frm 12
      regs | coverage) "$here/$check.sh" "$d/$check" "$d/src" ;;
      model1) ONLY1=1 "$here/model.sh" "$d/$check" "$d/src" ;;
      model2) ONLY2=1 "$here/model.sh" "$d/$check" "$d/src" ;;
      *) "$here/single.sh" "$model" "$d/$check" "$d/src" "$check" ;;
    esac > "$d/$check.log" 2>&1
    result=$(grep '^CAUGHT' "$d/$check.log" | head -1)
    [ -z "$result" ] || break
  done
  rm -rf "$d/src"
  if [ "$name" = control ]; then
    total=$((total - 1))
    if [ -z "$result" ] && [ "$(cat "$d"/*.log | grep -c '^MISSED')" = "$(wc -w <<< "$checks")" ]; then echo "PASS control: the unchanged RTL breaks nothing"
    else echo "FAIL control: $(cat "$d"/*.log | tr '\n' ' ')"; fail=1; fi
    continue
  fi
  # which instructions a trap discards is what hazard.sv says here; that it says the right thing is for the core to show
  if [ "$name" = trap-M ] && [ -z "$result" ]; then echo "KNOWN mutant $name: missed; a trap that does not flush Memory is for the core proof"; total=$((total - 1)); continue; fi
  if [ -n "$result" ]; then echo "PASS mutant $name: caught by ${result#CAUGHT }"; caught=$((caught + 1))
  else echo "FAIL mutant $name: missed: $(grep -hE '^(MISSED|UNFINISHED|FAIL)' "$d"/*.log | tr '\n' ' ')"; fail=1; fi
done << 'EOF'
control@fpu/fpu.sv@regs commit@
stall-none@hazard/hazard.sv@regs@s/\(StructuralStallD \| FPUStallD\) & ~FlushDCause/StructuralStallD \& ~FlushDCause/
stall-div@hazard/hazard.sv@pipe1@s/StallECause = \(DivBusyE \| FDivBusyE\)/StallECause = (DivBusyE)/
bubble-E@hazard/hazard.sv@regs commit@s/FlushE = LatestUnstalledE \| FlushECause/FlushE = FlushECause/
bubble-M@hazard/hazard.sv@pipe1 commit regs@s/FlushM = LatestUnstalledM \| FlushMCause/FlushM = FlushMCause/
trap-W@hazard/hazard.sv@commit regs@s/assign FlushWCause = TrapM/assign FlushWCause = 1'b0/
trap-M@hazard/hazard.sv@commit@s/assign FlushMCause = TrapM \| RetM/assign FlushMCause = RetM/
hz-match-z@fpu/fhazard.sv@regs@s/ \| \(\(Adr3D == RdE\) & ZEnD\)//
hz-match-y@fpu/fhazard.sv@regs@s/\(Adr2D == RdE\) & YEnD/(Adr2D == RdE) \& ZEnD/
hz-stall-M@fpu/fhazard.sv@regs@s/FPUStallD = MatchDE & FRegWriteE/FPUStallD = MatchDE \& FRegWriteM/
fwd-x-we@fpu/fhazard.sv@regs@s/\(Adr1E == RdW\) & FRegWriteW/(Adr1E == RdW)/
fwd-y-wrong@fpu/fhazard.sv@regs@s/ForwardYE = 2'b01/ForwardYE = 2'b10/
fwd-z-none@fpu/fhazard.sv@regs@s/ForwardZE = 2'b01/ForwardZE = 2'b00/
fwd-y-adr@fpu/fhazard.sv@regs@s/\(Adr2E == RdW\)/(Adr2E == RdM)/
ctl-flushE@fpu/fctrl.sv@regs commit@s/(DECtrlReg3\(clk, reset,) FlushE/\1 1'b0/
ctl-flushM@fpu/fctrl.sv@regs commit@s/(EMCtrlReg \(clk, reset,) FlushM/\1 1'b0/
ctl-flushW@fpu/fctrl.sv@commit regs@s/(MWCtrlReg\(clk, reset,) FlushW/\1 1'b0/
ctl-stallW@fpu/fctrl.sv@commit regs@s/(MWCtrlReg\(clk, reset, FlushW,) ~StallW/\1 1'b1/
adr-stallE@fpu/fctrl.sv@regs@s/(DEAdrReg\(clk, reset, FlushE,) ~StallE/\1 1'b1/
start-flushE@fpu/fctrl.sv@model1@s/(DEFDivStartReg\(clk, reset,) FlushE/\1 1'b0/
frm-static@fpu/fctrl.sv@FROUND@s/RM_DYN\) \? FRM_REGW : Funct3D;/RM_DYN) ? Funct3D : Funct3D;/
frm-late@fpu/fctrl.sv@pipe3@s/\{FRegWriteE, FResSelE, PostProcSelE, FrmE,/{FRegWriteE, FResSelE, PostProcSelE, FRM_REGW,/
ldst-bit@fpu/fctrl.sv@regs commit@s/FpLoadStoreM = FResSelM\[1\]/FpLoadStoreM = FResSelM[0]/
rm-reserved@fpu/fctrl.sv@coverage@s/FRM_REGW == 3'b101 \| FRM_REGW == 3'b110/FRM_REGW == 3'b101/
z-enable@fpu/fctrl.sv@regs@s/(assign ZEnD       = ).*;/\11'b0;/
x-enable-class@fpu/fctrl.sv@regs@s/\(\(\(FResSelD == 2'b10\) & ~FWriteIntD\)/(((FResSelD == 2'b10))/
fsm-stallM@fpu/fdivsqrt/fdivsqrtfsm.sv@pipe1 model2@s/\(state == IDLE\) & ~StallM/(state == IDLE)/
fsm-stallM-1@fpu/fdivsqrt/fdivsqrtfsm.sv@model1@s/\(state == IDLE\) & ~StallM/(state == IDLE)/
fsm-held@fpu/fdivsqrt/fdivsqrtfsm.sv@pipe1 model2@s/reset \| FlushE & ~StallM/reset | FlushE/
fsm-noflush@fpu/fdivsqrt/fdivsqrtfsm.sv@model2 pipe1@s/if \(reset \| FlushE & ~StallM\)/if (reset)/
fsm-done@fpu/fdivsqrt/fdivsqrtfsm.sv@pipe1 model2@s/if \(StallM\) state <= DONE/if (1'b0) state <= DONE/
fsm-special@fpu/fdivsqrt/fdivsqrtfsm.sv@pipe1 pipe2@s/SpecialCaseReg\(clk, reset, IFDivStartE/SpecialCaseReg(clk, reset, 1'b1/
fsm-busy@fpu/fdivsqrt/fdivsqrtfsm.sv@pipe1@s/\(state == BUSY\) \| IFDivStartE/(state == BUSY)/
div-class@fpu/fpu.sv@pipe1@s/assign StallUnpackedM = .*/assign StallUnpackedM = StallM;/
div-class2@fpu/fpu.sv@pipe1@s/~IFDivStartE \| FDivDoneE\)/~IFDivStartE)/
div-exp@fpu/fdivsqrt/fdivsqrtpreproc.sv@pipe1@s/expreg\(clk, IFDivStartE/expreg(clk, ~StallM/
w-stall@fpu/fpu.sv@pipe4 regs@s/(MWRegFp\(clk, reset, FlushW,) ~StallW/\1 1'b1/
cvt-stallW@fpu/fpu.sv@pipe3@s/(MWRegIntCvtRes\(clk, reset, FlushW,) ~StallW/\1 1'b1/
m-stall-fp@fpu/fpu.sv@pipe4@s/(EMFpReg7 \(clk, reset, FlushM,) ~StallM/\1 1'b1/
m-stall-fma@fpu/fpu.sv@pipe0@s/(EMRegFma4\(clk, reset, FlushM,) ~StallM/\1 1'b1/
m-stall-cvt@fpu/fpu.sv@pipe3@s/(EMRegCvt\(clk, reset, FlushM,) ~StallM/\1 1'b1/
m-stall-store@fpu/fpu.sv@pipe4@s/(FWriteDataMReg \(clk, reset, FlushM,) ~StallM/\1 1'b1/
flag-flush@fpu/fpu.sv@model2 commit@s/(EMRegCmpFlg \(clk, reset,) FlushM/\1 1'b0/
fli-stall@fpu/fpu.sv@pipe4@s/(Rs1EReg\(clk, reset, FlushE,) ~StallE/\1 1'b1/
rd-stall@fpu/fpu.sv@regs@s/(DEReg2\(clk, reset, FlushE,) ~StallE/\1 1'b1/
rd-port@fpu/fpu.sv@regs@s/fzemux \(FRD3E/fzemux (FRD2E/
load-select@fpu/fpu.sv@pipe4@s/ReadDataW, FResSelW\[1\]/ReadDataW, FResSelM[1]/
rf-we@fpu/fpu.sv@regs@s/\.we4\(FRegWriteW\)/.we4(FRegWriteM)/
rf-adr@fpu/fpu.sv@regs@s/\.a4\(RdW\)/.a4(RdM)/
flags-replace@privileged/csru.sv@commit@s/FFLAGS_REGW \| SetFflagsM/SetFflagsM/
flags-flushed@privileged/csru.sv@commit@s/\(\|SetFflagsM & InstrValidNotFlushedM\)/(|SetFflagsM)/
frm-write@privileged/csru.sv@commit@s/CSRWriteValM\[7:5\]/CSRWriteValM[6:4]/
fs-dirty@privileged/csrsr.sv@commit@s/FRegWriteM \| WriteFRMM \| SetOrWriteFFLAGSM/WriteFRMM | SetOrWriteFFLAGSM/
fs-dirty2@privileged/csrsr.sv@commit@s/FRegWriteM \| WriteFRMM \| SetOrWriteFFLAGSM/FRegWriteM | WriteFRMM/
int-we@ieu/controller.sv@commit@s/RegWriteE = IEURegWriteE \| FWriteIntE/RegWriteE = IEURegWriteE/
int-stall@ieu/controller.sv@commit@s/FCvtIntStallD = FCvtIntE & MatchDE/FCvtIntStallD = 1'b0/
int-mux@ieu/datapath.sv@commit@s/IFResultW, FCvtIntResW, FCvtIntW/IFResultW, FCvtIntResW, FCvtIntW \& ~StallW/
mv-sign@fpu/fpu.sv@FMV_X_W@s/\{\{P\.FLEN-P\.S_LEN\{mvsgn\}\}/{{P.FLEN-P.S_LEN{1'b0}}/
load-box@lsu/subwordread.sv@LOAD_FP@s/HalfwordM\[15\] \| FpLoadStoreM/HalfwordM[15]/
EOF
echo "$caught of $total mutants are caught by a run from reset"
exit $fail
