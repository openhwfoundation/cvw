#!/usr/bin/env bash
# Show that the core proof can fail.  Each mutant is one change to a scratch copy of the RTL.
# Usage: mutants.sh <workdir> [name...]      BMCTIME=<s> bounds each search for a failing program from reset, TRACE=1 writes it as a VCD file (slow),
# NOIND=1 leaves the induction out
# The list gives the guide of covers.svh and the number of steps.  a:b searches b steps and looks at the claims from step a on, to save time.
# The column after the steps names the claims that the search looks at.  The induction after it looks at all of them.
# Results, strongest first:
#   RESET      a program from reset breaks a theorem or a requirement of the cache, so the change is certainly caught
#   FUNCTION   pmp.sh finds an access that the changed PMP checker decides otherwise
#   INDUCTION  only the induction fails.  That may start from a state that no program reaches; "helper" means that no theorem failed
#   MISSED     everything passes.  Exit code 1
# Not listed, because it changes nothing: the FS test in FLSFunctD of controller.sv.  The IEU calls FP accesses illegal in any case, and the FPU decides.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
work=$(mkdir -p "$1" && cd "$1" && pwd); shift
only=" $* "
fail=0 reset=0 induction=0 missed=0
while IFS='|' read -r name file guide steps claims expr; do
  [[ "$name" == '# '* ]] && continue
  [ "$only" != "  " ] && [[ "$only" != *" $name "* ]] && continue
  d=$work/$name
  rm -rf "$d"; mkdir -p "$d"; cp -rL "$root/src" "$d/src"
  sed -i -E "$expr" "$d/src/$file"
  if cmp -s "$d/src/$file" "$root/src/$file"; then echo "ERROR $name: the change does not apply"; fail=1; continue; fi
  if ! "$here/build.sh" "$d/out" "$d/src" > "$d/build.txt" 2>&1; then echo "ERROR $name: does not build"; fail=1; continue; fi
  if [ "$guide" = pmp ]; then      # a change to the PMP checker, which has its own proof
    if "$here/pmp.sh" "$d/pmp" "$d/src" > "$d/pmp.txt" 2>&1; then echo "MISSED $name"; missed=$((missed + 1)); fail=1
    elif grep -q 'Assert failed' "$d/pmp/pmp.log"; then echo "FUNCTION $name: pmp.sh fails"; reset=$((reset + 1)); else echo "ERROR $name: pmp.sh gave no answer"; fail=1; fi
    rm -rf "$d/src"; continue
  fi
  # the search from reset; a guide narrows it to programs of one kind, which are still real programs
  if ! SMALL_DCACHE=$([ "$guide" = 20 ] && echo 1) DEFS="-D PMP_REAL -D GUIDE=$guide" "$here/build.sh" "$d/guided" "$d/src" >> "$d/build.txt" 2>&1; then echo "ERROR $name: guided build"; fail=1; continue; fi
  rm -rf "$d/src"
  # only the claims that this change should break, for speed
  yosys -q -p "read_rtlil $d/guided/refine.il
    delete t:\$cover
    select -set keep n:*${claims//,/* n:*}*
    delete t:\$assert @keep %d
    select -assert-min 1 t:\$assert
    opt_clean -purge
    dffunmap
    write_smt2 -wires $d/search.smt2" >> "$d/build.txt" 2>&1 || { echo "ERROR $name: no such claim"; fail=1; continue; }
  timeout "${BMCTIME:-1200}" yosys-smtbmc -s bitwuzla --presat -t "$steps" ${TRACE:+--dump-vcd "$d/bmc.vcd"} "$d/search.smt2" > "$d/bmc.log" 2>&1
  claim=$(grep -o 'Assert failed in rv64gc_refine: .*' "$d/bmc.log" | sed 's/.*: //' | sort -u | head -1)
  step=$(grep -o 'Checking assertions in step [0-9]*' "$d/bmc.log" | tail -1 | grep -o '[0-9]*$')
  if [ -n "$claim" ]; then echo "RESET $name: a program breaks $claim in step $step"; reset=$((reset + 1)); continue; fi
  if [ "${NOIND:-0}" = 1 ]; then echo "OPEN $name: nothing found from reset up to step ${step:-0}"; fail=1; continue; fi
  # the theorems and requirements first, and the helper invariants only when all of these hold
  "$here/induct.py" "$d/out/refine.smt2" -j "${JOBS:-4}" -t 900 -k 'thm_|req_' > "$d/ind.log" 2>&1
  grep -q '^FAIL ' "$d/ind.log" || "$here/induct.py" "$d/out/refine.smt2" -j "${JOBS:-4}" -t 900 > "$d/ind.log" 2>&1
  claims=$(grep '^FAIL ' "$d/ind.log" | cut -d' ' -f2 | tr '\n' ' ')
  if [ -n "$claims" ]; then
    kind=helper; [[ "$claims" == *thm_* || "$claims" == *req_* ]] && kind=theorem
    echo "INDUCTION $name: $kind, $claims; nothing found from reset up to step ${step:-0}"; induction=$((induction + 1))
  elif ! grep -q '^PASS ' "$d/ind.log"; then echo "ERROR $name: the induction gave no answer"; fail=1
  else echo "MISSED $name"; missed=$((missed + 1)); fail=1; fi
done <<'LIST'
fwd_m|ieu/controller.sv|1|26|thm_ops|s/ForwardAE = 2'b10/ForwardAE = 2'b00/
load_stall|ieu/controller.sv|4|40|thm_ops|s/assign LoadStallD = .*/assign LoadStallD = 1'b0;/
mdu_stall|ieu/controller.sv|1|28|thm_ops|s/assign MDUStallD = .*/assign MDUStallD = 1'b0;/
store_stall|ieu/controller.sv|4|40|req_loadstore|s/assign StoreStallD = .*/assign StoreStallD = 1'b0;/
lb_sign|lsu/subwordread.sv|1|26|thm_regs|s/\{\(P.LLEN-8\)\{ByteM\[7\]/{(P.LLEN-8){ByteM[6]/
fetch_spill|ifu/spill.sv|5|34|thm_instr|s/CacheableF \? &PCF/CacheableF ? 1'b0 \& \&PCF/
align_none|lsu/align.sv|2|45|thm_mem|s/(3'b011: PotentialSpillM = ).*double.*/\11'b0;/
align_mask|lsu/align.sv|2|45|thm_mem|s/ByteMaskExtendedM\}, \/\/ spill, second/ByteMaskM}, \/\/ spill, second/
bp_wrong|ifu/bpred/bpred.sv|1|34|thm_ops|s/\(PCCorrectE != PCD\)/(PCCorrectE[P.XLEN-1:3] != PCD[P.XLEN-1:3])/
fence_pc|ifu/bpred/bpred.sv|6|34|thm_ops|s/\(PCE, PCF, BPWrongM, NextValidPCE\)/(PCE, PCF, 1'b0, NextValidPCE)/
div_flush|hazard/hazard.sv|1|34|thm_div|s/\(BPWrongE & ~\(DivBusyE \| FDivBusyE\)\)/BPWrongE/
xperm_op|ieu/bmu/bmuctrl.sv|1|26|thm_unit|s/(0010100_010: BMUControlsD = .BMUCTRLW'b000_0110_000)1/\10/
bus_size|ebu/ahbcacheinterface.sv|3|32|thm_xfer|s/sizemux\(\.d0\(Size\)/sizemux(.d0(3'b010)/
sltu|ieu/alu.sv|1|26|thm_regs|s/assign LTU( *)= .*;/assign LTU\1= LT;/
link_comp|ifu/ifu.sv|1|26|thm_ops|s/PCLinkE = PCE \+ \(CompressedE/PCLinkE = PCE + (1'b0/
trap_mpp|privileged/csrsr.sv|17|24:40|thm_csrs|s/STATUS_MPP  <= PrivilegeModeW;/STATUS_MPP  <= 2'b11;/
mret_mie|privileged/csrsr.sv|17|20:44|thm_csrs|s/STATUS_MIE      <= STATUS_MPIE;/STATUS_MIE      <= 1'b1;/
sret_spp|privileged/csrsr.sv|18|45:60|thm_csrs|s/STATUS_SPP  <= PrivilegeModeW\[0\];/STATUS_SPP  <= 1'b1;/
sret_tsr|privileged/privdec.sv|28|42:60|thm_trap|s/PrivilegeModeW == P.S_MODE & ~STATUS_TSR/PrivilegeModeW == P.S_MODE/
int_deleg|privileged/trap.sv|19|55|thm_csrs|s/InterruptM \? MIDELEG_REGW/InterruptM ? MEDELEG_REGW/
int_prio|privileged/trap.sv|11|32|thm_mtrap|s/(else if \(ValidIntsM\[)3(\]\) +CauseM = 5'd)3;/\17\27;/
int_commit|privileged/trap.sv|11|55|thm_mem,thm_once,req_|s/assign Committed     = CommittedM \| CommittedF;/assign Committed     = CommittedF;/
trap_fill|privileged/trap.sv|12|50|thm_instr,req_|s/\(ExceptionM & ~CommittedF\)/ExceptionM/
wfi_pc|privileged/trap.sv|13|38|thm_mtrap,thm_waited|s/\(Committed \| WaitedM\)/Committed/
csr_flush|ieu/controller.sv|39|30|thm_trap|s/assign CSRWriteFenceM = CSRWriteM \| FenceM;/assign CSRWriteFenceM = FenceM;/
tval_ill|privileged/csr.sv|1|26|thm_mtrap|s/2: ( +)NextFaultXtvalM = .*/2: \1NextFaultXtvalM = '0;/
tval_split|lsu/align.sv|12|50|thm_mtrap|s/(ieuadrxtvalmmux.*)\.s\(SelSpillM\)/\1.s(1'b0)/
pmp_locked|privileged/csrm.sv|29|32|thm_pmp|s/assign CFGLocked\[i\] = .*/assign CFGLocked[i] = 1'b0;/
stip_src|privileged/csri.sv|14|34|thm_regs|s/assign STIP = ENVCFG_STCE \? STimerInt : /assign STIP = /
mprv|mmu/mmu.sv|15|36|thm_trap|s/IMMU \? PrivilegeModeW : \(STATUS_MPRV \? STATUS_MPP : PrivilegeModeW\)/PrivilegeModeW/
counteren|privileged/csrc.sv|30|36:60|thm_trap|s/P.S_MODE \| SCOUNTEREN_REGW\[CounterNumM\]/P.S_MODE | 1'b1/
fencei_i|ieu/controller.sv|20|42:60|thm_instr|s/assign InvalidateICacheD = FenceID;/assign InvalidateICacheD = 1'b0;/
fencei_d|ieu/controller.sv|20|42:60|thm_instr,thm_clean|s/assign FlushDCacheD = FenceID;/assign FlushDCacheD = 1'b0;/
sc_always|lsu/lrsc.sv|21|50|thm_mem,thm_regs|s/assign SquashSCM = .*/assign SquashSCM = 1'b0;/
sc_keep|lsu/lrsc.sv|21|50|thm_resv|s/else if \(scM\) ReservationValidM = 1'b0;/else if (1'b0) ReservationValidM = 1'b0;/
lr_flush|lsu/atomic.sv|21|50|thm_resv|s/assign MemReadM = PreLSURWM\[1\] & ~LSUFlushW;/assign MemReadM = PreLSURWM[1];/
amo_max|lsu/amoalu.sv|1|32|thm_mem|s/assign cmp = ltAMO \^ LSUFunct7M\[4\];/assign cmp = ltAMO;/
amo_w|lsu/amoalu.sv|1|32|thm_mem|s/assign lt = w64 \? lt32 : lt64;/assign lt = lt64;/
amo_align|mmu/mmu.sv|23|36|thm_trap|s/P.ZICCLSM_SUPPORTED & \(AtomicAccessM \| ~Idempotent\)/P.ZICCLSM_SUPPORTED \& ~Idempotent/
amo_region|mmu/pmachecker.sv|1|32|thm_trap|s/ \| AtomicAccessM & ~AtomicAllowed//
cbo_env|privileged/csr.sv|27|55|thm_trap|s/\(MENVCFG_REGW\[7:4\] & SENVCFG_REGW\[7:4\]\)/SENVCFG_REGW[7:4]/
cbo_inval|ieu/controller.sv|70|75|thm_cbo|s/\(ENVCFG_CBE\[1:0\] == 2'b01\)\)/1'b0)/
cbo_clean|cache/cachefsm.sv|26|50|thm_cbo|s/\(CMOpM\[CMO_CLEAN\] \| CMOpM\[CMO_FLUSH\]\) & Hit & HitLineDirty/1'b0/
cbo_zero|lsu/lsu.sv|73|50|req_zero|s/LSUCMOpM\[CMO_ZERO\] \? 0 : WriteDataM/WriteDataM/
pmp_low|mmu/pmpadrdec.sv|pmp|1|-|s/PMPAdr, 2'b00\};/PMPAdr, 2'b01};/
pmp_cbo|mmu/pmpchecker.sv|pmp|1|-|s/(assign PMPCBOMAccessFault .*)~MatchingR;/\1~MatchingW;/
walk_fence|ifu/ifu.sv|1|30|thm_fenced|s/assign TLBFlush = sfencevmaM & ~StallMQ;/assign TLBFlush = 1'b0;/
walk_sum|mmu/mmu.sv|1|34|thm_seen|s/\.STATUS_MXR, \.STATUS_SUM, \.STATUS_MPRV/.STATUS_MXR, .STATUS_SUM(1'b0), .STATUS_MPRV/
walk_blame|mmu/hptw.sv|71|85|thm_once|s/WalkPageFaultM & DTLBWalk & MemRWM\[1\]/WalkPageFaultM \& MemRWM[1]/
walk_sticky|ifu/ifu.sv|74|75|thm_trap|s/if \(reset \| ~StallF\) ITLBWalkFaultHeldF/if (reset) ITLBWalkFaultHeldF/
walk_squash|lsu/lsu.sv|72|72|thm_mem2,req_noflush|s/LSULoadPageFaultM \| LSUStoreAmoPageFaultM \| LSULoadAccessFaultM/LSULoadAccessFaultM/
walk_spill|ifu/spill.sv|36|75|thm_instr|s/~IFUCacheBusStallF & ~ITLBMissOrUpdateRawF/~IFUCacheBusStallF/
walk_flush|lsu/lsu.sv|38|72|req_|s/LSUFlushW = HPTWFlushW \| FlushW/LSUFlushW = FlushW/
walk_done|lsu/lsu.sv|37|72|thm_reg2|s/(assign MemAccessPerformedM = .*) & ~SelHPTW;/\1;/
walk_lost|lsu/lsu.sv|38|72|thm_mem2|s/(assign MemAccessPerformedM = .*) & ~SelHPTW;/\1;/
# FP
trap_m|hazard/hazard.sv|51|36|thm_ops,thm_pc,thm_csrs,thm_regs,thm_fregs|s/assign FlushMCause = TrapM \| RetM/assign FlushMCause = RetM/
trap_w|hazard/hazard.sv|50|50|thm_fregs,thm_regs,thm_env|s/assign FlushWCause = TrapM;/assign FlushWCause = 1'b0;/
f_flush|ieu/controller.sv|47|44|thm_fpop|s/assign CSRWriteFenceM = CSRWriteM \| FenceM;/assign CSRWriteFenceM = FenceM;/
f_stall|fpu/fhazard.sv|49|55|thm_fpop|s/assign FPUStallD = .*/assign FPUStallD = 1'b0;/
f_fwdx|fpu/fhazard.sv|40|40|thm_fpop|s/ForwardXE = 2'b01;/ForwardXE = 2'b00;/
f_fwdz|fpu/fhazard.sv|49|55|thm_fpop|s/ForwardZE = 2'b01;/ForwardZE = 2'b00;/
f_cvtstall|ieu/controller.sv|44|40|thm_ops|s/assign FCvtIntStallD = .*/assign FCvtIntStallD = 1'b0;/
f_xwrite|ieu/controller.sv|53|36|thm_regs|s/assign RegWriteE = IEURegWriteE \| FWriteIntE;/assign RegWriteE = IEURegWriteE;/
f_xres|ieu/datapath.sv|53|36|thm_regs|s/(resultmuxM\(IEUResultM, FIntResM, )FWriteIntM/\11'b0/
f_xcvt|ieu/datapath.sv|44|40|thm_regs|s/(cvtresultmuxW\(IFResultW, FCvtIntResW, )FCvtIntW/\11'b0/
f_loadx|ieu/controller.sv|43|44|thm_regs|s/(ControlsD = .CTRLW'b)0(_000_01_10_001_0_0_0_0_0_0_0_0_0_00_0_1; \/\/ flw)/\11\2/
f_store|lsu/lsu.sv|41|55|thm_mem|s/(datamux\(.*FWriteDataM, )LSUFpLoadStoreM/\11'b0/
f_box|lsu/subwordread.sv|43|50|thm_fregs|s/HalfwordM\[15\] \| FpLoadStoreM/HalfwordM[15]/
f_dirty|privileged/csrsr.sv|40|40|thm_csrs|s/FRegWriteM \| WriteFRMM \| SetOrWriteFFLAGSM/WriteFRMM | SetOrWriteFFLAGSM/
f_flagfs|privileged/csrsr.sv|53|36|thm_csrs|s/FRegWriteM \| WriteFRMM \| SetOrWriteFFLAGSM/FRegWriteM | WriteFRMM/
f_flagtrap|privileged/csru.sv|50|50|thm_env|s/\(\|SetFflagsM & InstrValidNotFlushedM\)/(|SetFflagsM)/
f_flagor|privileged/csru.sv|40|50|thm_env|s/FFLAGS_REGW \| SetFflagsM;/SetFflagsM;/
f_frm|privileged/csru.sv|47|40|thm_env|s/CSRAdrM == FRM \| CSRAdrM == FCSR/CSRAdrM == FCSR/
f_offop|fpu/fctrl.sv|1|32|thm_trap|s/if \(STATUS_FS == 2'b00\)/if (1'b0)/
f_busy|hazard/hazard.sv|45|50|thm_fdone|s/StallECause = \(DivBusyE \| FDivBusyE\)/StallECause = (DivBusyE)/
f_legal|ifu/ifu.sv|40|36|thm_trap|s/IllegalIEUInstrD & \(IllegalFPUInstrD \| !P.F_SUPPORTED\)/IllegalIEUInstrD/
# Progress
arb_stuck|ebu/ebufsmarb.sv|31|20:50|thm_falls|s/ARBITRATE: if \(HREADY & ~both\)/ARBITRATE: if (1'b0)/
bus_stuck|ebu/buscachefsm.sv|31|20:50|thm_falls|s/MEM3:        if \(Stall\)/MEM3:        if (1'b1)/
walk_restart|mmu/hptw.sv|63|70|thm_falls|/hptw-update-pte-wait/{n;s/NextWalkerState = LEAF/NextWalkerState = InitialWalkerState/}
walk_845|mmu/hptw.sv|64|65|thm_falls|s/^(      FAULT:      if \()CommittedF\)/\11'b0)/
walk_stuck|mmu/hptw.sv|65|65|thm_falls|s/^(      FAULT:      if \()CommittedF\)/\11'b1)/
walk_chain|mmu/hptw.sv|63|70|thm_falls|s/else if \(DTLBWalk & ITLBWalkPending\) /else if (DTLBWalk) /
walk_nofill|mmu/hptw.sv|66|70|thm_falls|s/^(  assign DTLBWriteM = .*) & DTLBWalk;/\1 \& DTLBWalk \& ~ITLBWalkPending;/
wait_sfence|privileged/privdec.sv|67|40|thm_falls|s/assign WaitM = wfiM &/assign WaitM = (wfiM | sfencevmaM) \&/
wait_sfence2|privileged/privdec.sv|67|40|thm_falls|s/assign WaitM = wfiM &/assign WaitM = (wfiM | sfencevmaM) \&/;s/assign WaitedNextM = StallM & \(WaitM \| WaitedM\)/assign WaitedNextM = StallM \& (wfiM \& WaitM | WaitedM)/
wait_early|privileged/privdec.sv|13|40|thm_waits|s/assign WaitM = wfiM & ~IntPendingM/assign WaitM = wfiM/
fp_stall|hazard/hazard.sv|45|45|thm_falls|s/(StallECause = \(DivBusyE \| FDivBusyE)\)/\1 | FPUStallD)/
bubble|ieu/controller.sv|1|24|thm_commit|s/(InvalidateICacheE, FlushDCacheE, FenceE, )InstrValidE(, IntDivE)/\11'b1\2/
f_hang|fpu/fhazard.sv|53|40|thm_falls|s/assign FPUStallD = MatchDE \& FRegWriteE;/assign FPUStallD = MatchDE;/
f_walk845|mmu/hptw.sv|56|65|thm_falls|s/^(      FAULT:      if \()CommittedF\)/\11'b0)/
LIST
echo "$reset caught from reset, $induction by the induction only, $missed missed"
exit $fail
