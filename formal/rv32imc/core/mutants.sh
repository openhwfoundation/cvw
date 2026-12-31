#!/bin/bash
# Show that the core proof can fail.  Each mutant is one change to a scratch copy of the RTL.
# Usage: mutants.sh <workdir> [name...]      BMCTIME=<s> bounds each search for a failing program from reset
# Results, strongest first:
#   RESET      a program from reset breaks a theorem, so the change is certainly caught.  With a + after the guide, the
#              unchanged RTL then has to pass the same search
#   INDUCTION  only the induction fails.  That may start from a state that no program reaches; "helper" means that no theorem failed
#   MISSED     everything passes.  Exit code 1, except for the change that only ../units can see
#   ASSUMED    the change adds an assumption to the RTL, which no program can show.  ../../common/assumptions.py sees it
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
work=$(mkdir -p "$1" && cd "$1" && pwd); shift
only=" $* "
fail=0 reset=0 induction=0 missed=0
run() { # task of core.sby, output directory, limit in s
  (cd "$here" && SRC=$d/src LIMIT=$3 sby -f -d "$2" core.sby "$1") > "$2.txt" 2>&1
  [ -s "$2/model/design_prep.il" ]                          # otherwise the change does not build
}
broken() { grep -o 'Assert failed in rv32imc_refine: .*' "$1/logfile.txt" | sed 's/.*: //' | sort -u; }
while IFS='|' read -r name file guide expr; do
  [ "$only" != "  " ] && [[ "$only" != *" $name "* ]] && continue
  d=$work/$name
  rm -rf "$d"; mkdir -p "$d"; cp -r "$root/src" "$d/src"
  sed -i -E "$expr" "$d/src/$file"
  if cmp -s "$d/src/$file" "$root/src/$file"; then echo "ERROR $name: the change does not apply"; fail=1; continue; fi
  # the search from reset; a guide narrows it to programs of one kind, which are still real programs
  steps=11 number=
  if [[ "$guide" =~ ^[0-9]+\+?$ ]]; then steps=34 number=${guide%+}; fi
  [ "$guide" != ASSUME ] || steps=1
  mkdir "$d/core"
  search=$d/core/sby_core_theorem
  if ! GUIDE=$number DEPTH=$steps run core_theorem "$search" "${BMCTIME:-1200}"; then echo "ERROR $name: does not build"; fail=1; continue; fi
  if [ "$guide" = ASSUME ]; then
    rm -rf "$d/src"
    if "$here/../../common/assumptions.py" "$here/../assumptions.txt" "$d" "$search/model/design_prep.il" > "$d/assumptions.log"; then echo "MISSED $name"; missed=$((missed + 1)); fail=1
    else echo "ASSUMED $name: $(grep -m1 -o "assume at .*/$file:[0-9]*" "$d/assumptions.log" | sed 's/at .*src/at src/')"; fi
    continue
  fi
  claim=$(broken "$search" | head -1)
  step=$(grep -o 'Checking assertions in step [0-9]*' "$search/logfile.txt" | tail -1 | grep -o '[0-9]*$')
  if [ -n "$claim" ]; then
    rm -rf "$d/src"
    echo "RESET $name: a program breaks $claim in step $step"; reset=$((reset + 1))
    if [[ "$guide" == *+ ]]; then
      control=$d/core/control
      (cd "$here" && GUIDE=$number DEPTH=$((step + 1)) SRC=$root/src LIMIT=7200 sby -f -d "$control" core.sby core_theorem) > "$control.txt" 2>&1
      if grep -qs '^PASS 0 ' "$control/status"; then echo "CONTROL $name: the unchanged RTL passes the same search up to step $step"
      else echo "ERROR $name: the unchanged RTL does not pass the same search, see $control/logfile.txt"; fail=1; fi
    fi
    continue
  fi
  full=$d/core/sby_core
  run core "$full" 1800
  rm -rf "$d/src"
  claims=$(broken "$full" | tr '\n' ' ')
  if [ -n "$claims" ]; then
    kind=helper; [[ "$claims" == *thm_* ]] && kind=theorem
    echo "INDUCTION $name: $kind, $claims; nothing found from reset up to step ${step:-0}"; induction=$((induction + 1))
  elif ! grep -qs '^PASS 0 ' "$full/status"; then echo "ERROR $name: the induction gave no answer"; fail=1
  elif [ "$guide" = UNITS ]; then echo "MISSED $name: as expected; ../units catches it"
  else echo "MISSED $name"; missed=$((missed + 1)); fail=1; fi
done <<'LIST'
fwd_w|ieu/controller.sv||s/ForwardAE = 2'b01/ForwardAE = 2'b00/
load_stall|ieu/controller.sv||s/assign LoadStallD = .*/assign LoadStallD = 1'b0;/
mdu_stall|ieu/controller.sv||s/assign MDUStallD = .*/assign MDUStallD = 1'b0;/
csr_stall|ieu/controller.sv||s/assign CSRRdStallD = .*/assign CSRRdStallD = 1'b0;/
store_stall|ieu/controller.sv||s/assign StoreStallD = .*/assign StoreStallD = 1'b0;/
irom_row|ifu/irom.sv||s/assign RowP1 = Row \+ 1'b1/assign RowP1 = Row/
jal_target|ifu/bpred/staticbp.sv||s/InstrD\[20\], InstrD\[30:21\]/InstrD[30], InstrD[20], InstrD[29:21]/
lb_sign|lsu/subwordread.sv||s/\{\(P.LLEN-8\)\{ByteM\[7\]/{(P.LLEN-8){ByteM[6]/
spill|ifu/spill.sv|5|s/SelIROMF \? &PCF/SelIROMF ? 1'b0 \& \&PCF/
mtval_illegal|ifu/ifu.sv||s/CompressedM, InstrOrigM\)/1'b1, InstrOrigM)/
mtval_ebreak|privileged/csr.sv||s/^( *3: *NextFaultXtvalM = )PCM/\1'0/
trap_effect|privileged/csr.sv||s/InstrValidM & ~StallW & ~FlushW/InstrValidM \& ~StallW/
mret_mpie|privileged/csrsr.sv||s/STATUS_MPIE( *)<= 1'b1/STATUS_MPIE\1<= 1'b0/
mret_user|privileged/privdec.sv|3|s/(assign mretM.*rs1zeroM) & \(PrivilegeModeW == P.M_MODE\)/\1/
priority|privileged/trap.sv||s/StoreAmoMisalignedFaultM & ~P.ZICCLSM_SUPPORTED/1'b0/
user_counter|privileged/csrc.sv|4|s/^( *)MCOUNTEREN_REGW\[CounterNumM\]/\11'b1/
uart_size|mmu/adrdecs.sv||s/(P.UART_BASE.*)SIZE_B,/\1SIZE_BHW,/
vector|privileged/csr.sv|6|s/TVecAlignedM\[P.XLEN-1:6\], CauseM\[3:0\]/TVecAlignedM[P.XLEN-1:6], 1'b0, CauseM[2:0]/
int_committed|privileged/trap.sv|7|s/\(Committed \| WaitedM\) \?/(WaitedM) ?/
int_waited|privileged/trap.sv|8|s/\(Committed \| WaitedM\) \?/(Committed) ?/
int_order|privileged/trap.sv|6|s/if \(ValidIntsM\[3\]\)  /if (ValidIntsM[3] \& ~ValidIntsM[7])/
wfi_timeout|privileged/privdec.sv||s/STATUS_TW & PrivilegeModeW != P.M_MODE/STATUS_TW/
mul_flush|mdu/mdu.sv||s/\.FlushM, \.ForwardedSrcAE/.FlushM(1'b1), .ForwardedSrcAE/
wfi_stuck|wally/wallypipelinedcore.sv|9|s/\.ExternalStall\(ExtStall\),/.ExternalStall(ExtStall | (InstrValidE \& ~InstrValidM \& ifu.InstrE == 32'h10500073 \& ~priv.priv.ppr.InstrAccessFaultE)),/
load_word|lsu/lsu.sv||s/assign LSUHSIZE = LSUSizeM;/assign LSUHSIZE = MemRWM[1] ? 3'b010 : LSUSizeM;/
load_byte|lsu/lsu.sv||s/assign LSUHSIZE = LSUSizeM;/assign LSUHSIZE = MemRWM[1] ? 3'b000 : LSUSizeM;/
assume_nostall|hazard/hazard.sv|ASSUME|s/^endmodule/  always_comb assume (!ExternalStall);\nendmodule/
htrans_seq|ebu/ebu.sv||s/LSUSelect \? LSUHTRANSOut/LSUSelect ? {2{LSUHTRANSOut[1]}}/
hburst|ebu/ebu.sv||s/LSUSelect \? LSUHBURSTOut/LSUSelect ? 3'b011/
hmastlock|ebu/ebu.sv||s/assign HMASTLOCK = 1'b0/assign HMASTLOCK = 1'b1/
minstreth_clears|privileged/csrc.sv||s/(assign NextHPMCOUNTERM\[i\].* \? CSRWriteValM : )/\1(i == 2 \& CSRMWriteM \& CSRAdrM == 12'hB82 \& ~MCOUNTINHIBIT_REGW[2]) ? '0 : /
minstret_inc|privileged/csrc.sv|12+|s/~\(WriteHPMCOUNTERM\[i\] \|/~(WriteHPMCOUNTERM[i] \& i != 2 |/
minstreth_inc|privileged/csrc.sv||s/(~\(WriteHPMCOUNTERM.*)\)\};/\1 \& i != 2)};/
mcycleh_inc|privileged/csrc.sv||s/(~\(WriteHPMCOUNTERM.*)\)\};/\1 \& i != 0)};/
stall_obeyed|wally/wallypipelinedcore.sv|10+|s/assign ExtStall = .*/assign ExtStall = ExternalStall;/
mip_read_all|privileged/csrm.sv||s/, MIP_REGW\};/, MIP_REGW | {12{MIP_REGW[11]}}};/
mip_seip|privileged/csri.sv||s/\(SExtInt \& P.S_SUPPORTED\)/SExtInt/
tw_never|privileged/privdec.sv||s/(assign TWTimeoutM = .*)WaitCount\[P.WFI_TIMEOUT_BIT\];/\11'b0;/
tw_soon|privileged/privdec.sv|11|s/(assign TWTimeoutM = .*)WaitCount\[P.WFI_TIMEOUT_BIT\];/\1WaitCount[0];/
hpm_write_addr|privileged/csrc.sv||s/CSRAdrM == MHPMCOUNTERBASE \+ i\)/CSRAdrM == MHPMCOUNTERBASE + (i == 4 ? 3 : i))/
decomp_shared|ifu/decompress.sv|UNITS|s/rs2p, rds1p, 3'b100, rds1p/rs2p, rds1p, 3'b110, rds1p/
LIST
echo "$reset caught from reset, $induction by the induction only, $missed missed"
exit $fail
