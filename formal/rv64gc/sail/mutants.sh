# shellcheck shell=bash
# mutants.sh: sourced by check.sh.  Each mutant is one change to a scratch copy of the specification; the named proof must then
# fail on an assertion.  The Sail exports do not change.  A mutant counts only if the proof of the unchanged specification passed.
# Columns: name, proof (arith:<class> for one class of integer instructions; step:<assertion> tries that assertion first), file, change
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
clean=$spec
# In the large parts Sail is prepared once, with the module of the specification that the mutants change left open, and is then linked with each mutant
declare -A opened=([step]="rv64gc_priv priv privu" [access]="rv64gc_spec spec" [atomic]="rv64gc_spec spec" [cbo]="rv64gc_spec spec" [fp]="rv64gc_spec spec" [fpaccess]="rv64gc_spec spec")   # the module and its instances
open_part() { # <part>: makes $out/<part>/open.il
  local part=$1 dir=$out/$1 names= inst module
  [ ! -f "$dir/modules.il" ] || [ "$dir/open.il" -nt "$dir/modules.il" ] && return
  read -r module inst <<< "${opened[$part]}"
  for inst in $inst; do names+=" \\$module\$${part}_equiv.$inst"; done
  cat > "$dir/open.ys" << EOF
read_rtlil $dir/modules.il
hierarchy -check -top ${part}_equiv
proc
setattr -mod -set keep_hierarchy 1$names
setundef -undriven -anyseq
setundef -anyseq
opt -full
flatten
opt_clean -purge
memory_map
chformal -lower
opt -full
delete$names
write_rtlil $dir/open.part
EOF
  timeout "$limit" yosys -q -l "$dir/open.log" "$dir/open.ys" > "$dir/open.out" 2>&1 < /dev/null && mv "$dir/open.part" "$dir/open.il"
}
link_part() { # <part> <directory>: makes design.smt2 there from the specification in $spec
  local part=$1 dir=$2 module inst copies=
  read -r module inst <<< "${opened[$part]}"
  for inst in $inst; do copies+="copy \\$module\$only.one \\$module\$${part}_equiv.$inst"$'\n'; done
  printf '%s\n' '`include "config.vh"' 'import cvw::*;' '`include "parameter-defs.vh"' "module only; $module #(P) one(); endmodule" > "$dir/only.sv"
  # shellcheck disable=SC2046
  cat > "$dir/link.ys" << EOF
read_slang --top only --best-effort-hierarchy -I $root/config/rv64gc -I $root/config/shared $root/src/cvw.sv $(echo $(sources "$part")) $dir/only.sv
delete \only
proc
write_rtlil $dir/spec.il
design -reset
read_rtlil $out/$part/open.il
read_rtlil $dir/spec.il
$copies
hierarchy -check -top ${part}_equiv
setundef -undriven -anyseq
setundef -anyseq
flatten
opt_clean -purge
memory_map
opt -full
setundef -undriven -anyseq
setundef -anyseq
opt_clean
check -assert
select -assert-none t:\$*ff* t:\$mem*
dffunmap
write_smt2 -wires $dir/design.smt2
EOF
  timeout "$limit" yosys -q -m slang -l "$dir/link.log" "$dir/link.ys" > "$dir/link.out" 2>&1 < /dev/null && [ -f "$dir/design.smt2" ]
}
mutant() { # name, part, file, change
  local name=$1 part=$2 file=$3 expr=$4 dir=$out/m_$1 broken first= open=0
  [[ $part != step:* ]] || { first=${part#step:}; part=step; }
  [[ $part == arith:* ]] || [ -z "${opened[$part]:-}" ] || open=1
  spec=$out/mutants/$name
  rm -rf "$spec" "$dir"; mkdir -p "$spec" "$dir"
  cp "$clean"/{rv64gc_spec,rv64gc_priv,pmp_model}.sv "$spec"
  [ ! -f "$clean/rv64gc_fpspec.sv" ] || cp "$clean/rv64gc_fpspec.sv" "$spec"
  sed -i -E "$expr" "$spec/$file"
  if cmp -s "$spec/$file" "$clean/$file"; then echo "FAIL mutant $name: the change does not apply"; return 1; fi
  if [[ $part == arith:* ]]; then
    local class=${part#arith:}
    [ -f "$out/arith/$class/wallyspec.sv" ] || { echo "SKIP mutant $name: there is no export for $class"; return 0; }
    CLASSES=$class EXPORT=$out/arith SPEC=$spec "$mine/arith.sh" "$checkout" "$dir" 1 > "$dir.log" 2>&1 < /dev/null
    broken=$(grep -rhoE 'Assert failed in .*' "$dir" | sed 's/.*: //' | sort -u | tr '\n' ' ')
  else
    [ -f "$out/$part/spec.sv" ] || { echo "SKIP mutant $name: there is no export for $part"; return 0; }
    grep -qE "Status: PASSED|^PASS " "$out/$part/proof.log" 2> /dev/null || { echo "FAIL mutant $name: the unchanged proof of $part has not passed"; return 1; }
    cp "$out/$part"/{spec.sv,tops} "$out/$part"/*.svh "$dir"
    # shellcheck disable=SC2046
    if [ $open = 1 ]; then link_part "$part" "$dir"; else build "m_$name" "${part}_equiv" $(sources "$part") "$mine/${part}_equiv.sv" < /dev/null; fi ||
      { echo "FAIL mutant $name: does not build"; return 1; }
    [ -z "$first" ] || sweep "m_$name" "$solver" proof.log --first -k "^$first\$"
    grep -q '^FAIL .* sat ' "$dir/proof.log" 2> /dev/null || sweep "m_$name" "$solver" proof.log --first -k '^(?!sail_|eq_all)'
    broken=$(sed -n 's/^FAIL \(.*\) sat .*/\1/p' "$dir/proof.log" | sort -u | tr '\n' ' ')
  fi
  rm -rf "$dir"/*.sv "$dir"/*.smt2 "$dir"/*.il "$dir"/arith* "$dir"/*/*.il "$dir"/*/*.smt2 "$dir"/*/*.sv
  [ $open = 0 ] || echo "$broken" >> "$out/$part/broken.$$"
  if [ -n "$broken" ]; then echo "CAUGHT mutant $name in $part: $broken"; return 0; fi
  echo "FAIL mutant $name is not caught: see $dir"; return 1
}
for part in "${!opened[@]}"; do rm -f "$out/$part/broken.$$"; done
pids=()
while IFS='|' read -r name part file expr; do
  [ "$MUTANTS" = 1 ] || [[ " $MUTANTS " == *" $name "* ]] || [[ " $MUTANTS " == *" ${part%%:*} "* ]] || continue
  while [ "$(jobs -rp | wc -l)" -ge "$jobs" ]; do sleep 1; done
  [[ $part == arith:* ]] || [ -z "${opened[${part%:*}]:-}" ] || open_part "${part%:*}" || { echo "FAIL mutant $name: see $out/${part%:*}/open.out"; failed=1; continue; }
  mutant "$name" "$part" "$file" "$expr" &
  pids+=($!)
done << 'LIST'
branch_f3|decode|rv64gc_spec.sv|s/Legal = F3 != 3'b010 & F3 != 3'b011/Legal = F3 != 3'b010/
aes_round|decode|rv64gc_spec.sv|s/Rs2\[3:0\] <= 4'd10/Rs2[3:0] <= 4'd11/
lr_rs2|decode|rv64gc_spec.sv|s/F7\[6:2\] == 5'b00010 & Rs2 == 5'd0/F7[6:2] == 5'b00010/
cbo_rd|decode|rv64gc_spec.sv|s/F3 == 3'b010 & Rd == 5'd0/F3 == 3'b010/
mulw_f3|decode|rv64gc_spec.sv|s/F7 == 7'b0000001 & \(F3 == 3'b000 . F3\[2\]\)/F7 == 7'b0000001/
zexth_rs2|decode|rv64gc_spec.sv|s/7'b0110000: begin Legal = 1'b1; W = RorR; end   /7'b0110000, 7'b0110001: begin Legal = 1'b1; W = RorR; end   /
wfi_code|step:step_pc|rv64gc_priv.sv|s/(WfiInstr   = Sys .* Adr == )12'h105/\112'h104/
jalr_bit0|jump|rv64gc_spec.sv|s/\(Rs1Val \+ ImmI\) & ~64'd1/Rs1Val + ImmI/
link_size|jump|rv64gc_spec.sv|s/Compressed \? 64'd2 : 64'd4/64'd4/
bgeu_signed|jump|rv64gc_spec.sv|s/3'b111:  BranchTaken = Rs1Val >= Rs2Val/3'b111:  BranchTaken = $signed(Rs1Val) >= $signed(Rs2Val)/
sltiu|arith:itype|rv64gc_spec.sv|s/3'b011: begin Legal = 1'b1; W = \{63'b0, A < B\}/3'b011: begin Legal = 1'b1; W = {63'b0, $signed(A) < $signed(B)}/
sltu|arith:slt|rv64gc_spec.sv|s/10'b0000000_011: begin Legal = 1'b1; W = \{63'b0, A < B\}/10'b0000000_011: begin Legal = 1'b1; W = {63'b0, $signed(A) < $signed(B)}/
sraiw_sign|arith:shiftiw|rv64gc_spec.sv|s/Op\[3\] \? Sext32\(A\[31:0\]\) : A\) >>>/A) >>>/
addiw_sext|arith:addiw|rv64gc_spec.sv|s/WForm \? Sext32\(W\[31:0\]\) : W/W/
rd_high|arith:itype|rv64gc_spec.sv|s/Rd   = Instr\[11:7\]/Rd   = {1'b0, Instr[10:7]}/
auipc_imm|arith:upper|rv64gc_spec.sv|s/\{32\{Instr\[31\]\}\}, Instr\[31:12\]/{32{1'b0}}, Instr[31:12]/
byte_sign|access|rv64gc_spec.sv|s/\{56\{LoadShift\[7\]\}\}/{56{LoadShift[6]}}/
store_bytes|access|rv64gc_spec.sv|s/\(16'd1 << MemBytes\) - 16'd1\) << MemAdr\[2:0\]/(16'd1 << MemBytes) - 16'd1) << {MemAdr[2:1], 1'b0}/
second_pmp|access|rv64gc_spec.sv|s/InRAM\(MemPA2\) & PmpW2/InRAM(MemPA2)/
fault_line|access|rv64gc_spec.sv|s/DataFaultAdr = FirstOK \? MemLine2 : MemAdr/DataFaultAdr = MemAdr/
rom_store|access|rv64gc_spec.sv|s/Load \? InMem\(MemPA1\) : InRAM\(MemPA1\)/InMem(MemPA1)/
page_cause2|access|rv64gc_spec.sv|s/DataPage     = FirstOK \? DT2.PageFault : DT1.PageFault/DataPage     = DT1.PageFault/
page_second|access|rv64gc_spec.sv|s/Bare\(MemLine2\) : DataT2/Bare(MemLine2) : {DT1.PageFault, DT1.WalkFault, DT1.Adr[55:6] + 50'd1, 6'b0}/
page_mprv|access|rv64gc_spec.sv|s/4'd0 . DataPriv == P.M_MODE/4'd0 | Priv == P.M_MODE/
io_misaligned|access|rv64gc_spec.sv|s/\(Device & Aligned\)/Device/
sc_address|atomic|rv64gc_spec.sv|s/Resv & ResvAdr == MemPA1\[55:3\]/Resv/
sc_virtual|atomic|rv64gc_spec.sv|s/ResvAdr == MemPA1\[55:3\]/ResvAdr == MemAdr[55:3]/
amomax_unsigned|atomic|rv64gc_spec.sv|s/NewS > OldS/NewU > OldU/
amo_misaligned|atomic|rv64gc_spec.sv|s/InRAM\(MemPA1\) & Aligned/InRAM(MemPA1)/
lrw_sign|atomic|rv64gc_spec.sv|s/F3\[0\] \? LoadShift : Sext32\(LoadShift\[31:0\]\)/F3[0] ? LoadShift : {32'b0, LoadShift[31:0]}/
zero_pmp|cbo|rv64gc_spec.sv|s/Zero \? PmpW1 : PmpR1/PmpR1/
fetch_second|fetch|rv64gc_spec.sv|s/ . \(~Compressed & ~Fetch2OK\)//
fetch_adr|fetch|rv64gc_spec.sv|s/FetchFaultAdr = Fetch1OK \? PC2 : PC;/FetchFaultAdr = PC;/
fetch_page2|fetch|rv64gc_spec.sv|s/Fetch1OK \? FT2.PageFault : FT1.PageFault/FT1.PageFault/
fetch_next|fetch|rv64gc_spec.sv|s/\(&PC\[5:1\]\) \? FT2.Adr : FT1.Adr/FT1.Adr/
pmp_grain|pmp|rv64gc_spec.sv|s/PmpAdr = Cfg\[4\] \? \{Raw\[53:3\], 3'b111\}/PmpAdr = Cfg[4] ? {Raw[53:4], 4'b1111}/
prefetch_rd|prefetch|rv64gc_spec.sv|s/RdWrite = WritesRd & Rd != 5'd0/RdWrite = WritesRd/
mtval_illegal|step:eq_tval|rv64gc_priv.sv|s/IllegalInstr \? Raw/IllegalInstr ? 64'd0/
mpp_legal|step:eq_status|rv64gc_priv.sv|s/if \(CsrNew\[12:11\] != 2'b10\) //
int_order|step:eq_cause|rv64gc_priv.sv|s/Take\[3\] \? 5'd3 : Take\[7\] \? 5'd7/Take[7] ? 5'd7 : Take[3] ? 5'd3/
int_deleg|step:eq_priv|rv64gc_priv.sv|s/\(S.Priv == U . S.Priv == SUP & S.SIE\) \? IP/(S.Priv != M) ? IP/
mret_mprv|step:eq_status|rv64gc_priv.sv|s/S.MPRV & S.MPP == M/S.MPRV/
sret_tsr|step:eq_priv|rv64gc_priv.sv|s/S.Priv == SUP & ~S.TSR/S.Priv == SUP/
sfence_tvm|step:eq_flush|rv64gc_priv.sv|s/S.Priv == SUP & ~S.TVM\);/S.Priv == SUP);/
user_counter|step:step_pc|rv64gc_priv.sv|s/\(S.Priv == SUP . S.Scounteren\[Num\]\)/1'b1/
stimecmp_tm|step:step_pc|rv64gc_priv.sv|s/S.Mcounteren\[1\] & S.Menvcfg\[63\]\)/S.Mcounteren[1])/
instret_write|step:eq_instret|rv64gc_priv.sv|s/N.Instret = CsrNew;/N.Instret = CsrNew + 64'd1;/
inhibit_time|step:eq_counten|rv64gc_priv.sv|s/32'hFFFFFFFD/32'hFFFFFFFF/
read_only|step:step_pc|rv64gc_priv.sv|s/ & ~\(WriteReq & Adr\[11:10\] == 2'b11\)//
tw_machine|step:step_pc|rv64gc_priv.sv|s/S.TW & S.Priv != M/S.TW/
fetch_priority|step:eq_tval|rv64gc_priv.sv|s/Tval     = TakeInt \? '0 : FetchFault \? FetchFaultAdr/Tval     = TakeInt ? '0 : FetchFault ? PC/
seip_write|step:eq_ip|rv64gc_priv.sv|s/\{52'b0, S.IPsw\} : CsrVal/CsrVal : CsrVal/
fp_static|decode|rv64gc_fpspec.sv|s/: Rm <= 3'd4;/: Rm <= 3'd5;/
fp_dynamic|decode|rv64gc_fpspec.sv|s/\? Frm <= 3'd4/? Frm <= 3'd5/
fp_quad|decode|rv64gc_fpspec.sv|s/FmtOK = Fmt != 2'b11/FmtOK = 1'b1/
fp_off|decode|rv64gc_fpspec.sv|s/Legal = Found & FpOn/Legal = Found/
fcvtmod_rm|decode|rv64gc_fpspec.sv|s/Fmt == 2'b01 & Rm == 3'b001/Fmt == 2'b01/
fcvt_same|decode|rv64gc_fpspec.sv|s/Rs2\[1:0\] != Fmt \| Rs2 == 5'd4/1'b1 | Rs2 == 5'd4/
fmadd_rs3|fp|rv64gc_fpspec.sv|s/\{E.F1, E.F2, E.F3, E.WritesF\} = 4'b1111/{E.F1, E.F2, E.F3, E.WritesF} = 4'b1101/
fsqrt_rs1|fp|rv64gc_fpspec.sv|/FSQRT/,/end/s/\{E.F1, E.WritesF\} = 2'b11/{E.F1, E.WritesF} = 2'b01/
fclass_f|fp|rv64gc_fpspec.sv|/FMV.X/,/end/s/\{E.F1, E.WritesX\} = 2'b11/{E.F1, E.WritesF} = 2'b11/
fcvt_int|fp|rv64gc_spec.sv|s/W               = FpIntVal/W               = {32'b0, FpIntVal[31:0]}/
flw_box|fpaccess|rv64gc_spec.sv|s/\{32'hFFFFFFFF, LoadShift/{32'b0, LoadShift/
fsw_data|fpaccess|rv64gc_spec.sv|s/Fp \? FpStoreVal : Rs2Val/Rs2Val/
fp_dirty|step:eq_float|rv64gc_priv.sv|s/FpWritesF \| FpFlags != 5'd0/FpWritesF/
fp_accrue|step:eq_float|rv64gc_priv.sv|s/S.Fflags \| FpFlags/FpFlags/
pmp_lock_tor|step:eq_pmpaddr|rv64gc_priv.sv|s/S.PmpCfg\[\(i\+1\)%16\]\[4:3\] == 2'b01/1'b1/
fcsr_dirty|step:eq_float|rv64gc_priv.sv|s/12'h002: \{N.Frm, N.FS\} = \{CsrNew\[2:0\], 2'b11\}/12'h002: N.Frm = CsrNew[2:0]/
cbo_senvcfg|step:step_pc|rv64gc_priv.sv|s/\(S.Priv == U \? S.Senvcfg\[7:4\] : 4'b1111\)/4'b1111/
sie_mask|step:eq_deleg|rv64gc_priv.sv|s/N.IE = S.IE & ~MaskS . CsrNew\[11:0\] & MaskS/N.IE = S.IE \& ~SINTS | CsrNew[11:0] \& SINTS/
page_store|step:eq_cause|rv64gc_priv.sv|s/Store \? 5'd15 : 5'd13/5'd13/
satp_mode|step:eq_satp|rv64gc_priv.sv|s/\{4'd0, 4'd8, 4'd9, 4'd10\}\) N.Satp/{4'd0, 4'd1, 4'd8, 4'd9, 4'd10}) N.Satp/
LIST
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
spec=$clean
# The unchanged specification, linked in the same way, passes the assertions that failed
for part in "${!opened[@]}"; do
  [ -s "$out/$part/broken.$$" ] || continue
  mkdir -p "$out/m_unchanged_$part"
  if link_part "$part" "$out/m_unchanged_$part" && sweep "m_unchanged_$part" "$solver" proof.log -k "^($(xargs < "$out/$part/broken.$$" | tr ' ' '|'))\$"; then echo "CONTROL PASS sail $part linked without a change"
  else echo "FAIL sail $part linked without a change: see $out/m_unchanged_$part/proof.log"; failed=1; fi
done

# Errors in bound.py, on the circuit of cbo, which has cells of all kinds.  An assertion of the script, check_bound.py or an assertion of cells.il must fail.
bound_mutant() { # name, change
  local dir=$out/m_bound_$1 by=
  rm -rf "$dir"; mkdir -p "$dir"
  sed -E "$2" "$mine/bound.py" > "$dir/bound.py"
  if cmp -s "$dir/bound.py" "$mine/bound.py"; then echo "FAIL mutant $1 of bound.py: the change does not apply"; return 1; fi
  cp "$out/cbo/design.il" "$dir/"
  if ! timeout "$limit" python3 -B -I "$dir/bound.py" "$dir/design.il" "$dir/small.il" "$dir/cells.il" > "$dir/bound.log" 2>&1; then by="bound.py: $(tail -1 "$dir/bound.log" | cut -c1-80)"
  elif ! check_bound "$dir" > "$dir/check.log" 2>&1; then by="check_bound.py: $(tail -1 "$dir/check.log" | cut -c1-80)"
  else
    yosys -q -p "read_rtlil $dir/cells.il; opt_clean; write_smt2 -wires $dir/design.smt2" > "$dir/cells.log" 2>&1
    sweep "m_bound_$1" "$solver" proof.log -t 600 --first
    by=$(sed -n 's/^FAIL \(cell_.*\) sat .*/cells.il: \1/p' "$dir/proof.log")
  fi
  rm -f "$dir"/*.il "$dir"/*.smt2
  if [ -n "$by" ]; then echo "CAUGHT mutant $1 of bound.py by $by"; else echo "FAIL mutant $1 of bound.py is not caught: see $dir"; return 1; fi
}
if [ "$MUTANTS" = 1 ] || [[ " $MUTANTS " == *" bound "* ]]; then
  if grep -qsx "CHECKED certificate sail cbo" "$out/steps.log"; then
    while IFS='@' read -r name expr; do bound_mutant "$name" "$expr" < /dev/null || failed=1; done << 'LIST'
div_shift@s/value = a\[i:\] \+ \[ZERO\] \* i if/value = a[i + 1:] + [ZERO] * (i + 1) if/
mod_mask@s/else a\[:i\] \+ \[ZERO\] \* \(len\(a\) - i\)/else a[:i + 1] + [ZERO] * (len(a) - i - 1)/
high_bit@s/high \+= bits\[KEEP:\]/high += bits[KEEP + 1:]/
high_bits@s/high \+= bits\[KEEP:\]/high += bits[KEEP + 4:]/
product_width@s/len\(a\) \+ len\(b\)\)/len(a) + len(b) - 1)/
dividend_sign@s/if signed: zero = zero \+ \[a\[-1\]\]/if False: pass/
divisor_bit@s/else b\[KEEP:\]$/else b[KEEP + 1:]/
wrong_order@s/for p in reversed\(parts\) for b/for p in parts for b/
wrong_wire@s/bits = bits\[int\(lo or hi\) : int\(hi\) \+ 1\]/bits = bits[int(lo or hi) + (int(hi) > 90) : int(hi) + 1 + (int(hi) > 90)]/
no_free_value@s/new.make\("\$anyseq", len\(y\)\), y\)/[ZERO] * len(y), y)/
LIST
  else echo "SKIP the mutants of bound.py: the certificate of cbo is missing"; fi
fi
