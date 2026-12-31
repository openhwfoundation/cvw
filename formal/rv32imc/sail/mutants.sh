# shellcheck shell=bash
# mutants.sh: sourced by check.sh.  Each mutant is one change to a scratch copy of the specification; the named proof must then
# fail on an assertion.  The Sail exports do not change.  A mutant counts only if the proof of the unchanged specification passed.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
clean=$here/../core
while IFS='|' read -r name part file expr; do
  [ "$MUTANTS" = 1 ] || [[ " $MUTANTS " == *" $name "* ]] || continue
  [ -f "$out/$part/spec.sv" ] || { echo "SKIP mutant $name: there is no export for $part"; continue; }
  grep -qs '^PASS 0 ' "$out/sby_$part/status" || { echo "FAIL mutant $name: the unchanged proof of $part has not passed"; failed=1; continue; }
  spec=$out/mutants/$name sby=$out/m_$name
  rm -rf "$spec"; mkdir -p "$spec"
  cp "$clean/rv32imc_spec.sv" "$clean/rv32imc_priv.sv" "$spec"
  sed -i -E "$expr" "$spec/$file"
  if cmp -s "$spec/$file" "$clean/$file"; then echo "FAIL mutant $name: the change does not apply"; failed=1; continue; fi
  (cd "$here" && OUT=$out SPEC=$spec sby -f -d "$sby" sail.sby $part) > "$sby.txt" 2>&1 < /dev/null
  if [ ! -s "$sby/model/design_prep.il" ]; then echo "FAIL mutant $name: does not build, see $sby.txt"; failed=1; continue; fi
  broken=$(grep -o 'Assert failed in .*' "$sby/logfile.txt" | sed 's/.*: //' | sort -u | tr '\n' ' ')
  if [ -n "$broken" ]; then echo "CAUGHT mutant $name in $part: $broken"
  else echo "FAIL mutant $name is not caught: see $sby/logfile.txt"; failed=1; fi
  rm -rf "$sby/model" "$sby/src"
done << 'LIST'
branch_f3|decode|rv32imc_spec.sv|s/Legal = F3 != 3'b010 & F3 != 3'b011/Legal = F3 != 3'b010/
mul_f7|decode|rv32imc_spec.sv|s/MulDiv = F7 == 7'b0000001/MulDiv = F7[5:0] == 6'b000001/
wfi_code|decode|rv32imc_priv.sv|s/(WfiInstr = Sys & Adr == )12'h105/\112'h104/
fence_i|decode|rv32imc_spec.sv|s/7'b0001111: Legal = F3 == 3'b000/7'b0001111: Legal = F3[2:1] == 2'b00/
jalr_bit0|jump|rv32imc_spec.sv|s/\(Rs1Val \+ ImmI\) & ~32'd1/Rs1Val + ImmI/
link_size|jump|rv32imc_spec.sv|s/Compressed \? 32'd2 : 32'd4/32'd4/
rd_high|arith|rv32imc_spec.sv|s/Instr\[11:7\];/{1'b0, Instr[10:7]};/
sltu|arith|rv32imc_spec.sv|s/31'b0, Rs1Val < SrcB/31'b0, $signed(Rs1Val) < $signed(SrcB)/
sra|arith|rv32imc_spec.sv|s/\$signed\(Rs1Val\) >>> Shamt/Rs1Val >> Shamt/
mulh_half|muldiv|rv32imc_spec.sv|s/3'b001, 3'b010,/3'b001,/
quot_rem|muldiv|rv32imc_spec.sv|s/3'b100, 3'b101: RdVal = Quotient/3'b100: RdVal = Quotient/
mtval_zero|step|rv32imc_priv.sv|s/IllegalInstr \? Raw/IllegalInstr ? 32'd0/
mpp_legal|step|rv32imc_priv.sv|s/if \(CsrNew\[12:11\] == M . CsrNew\[12:11\] == U\) //
int_order|step|rv32imc_priv.sv|s/Pending\[0\] \? 5'd3 : 5'd7/Pending[1] ? 5'd7 : 5'd3/
mret_mprv|step|rv32imc_priv.sv|s/S.MPRV & S.MPP == M/S.MPRV/
user_counter|step|rv32imc_priv.sv|s/\(Num <= 5'd6 & S.CounterEn/(S.CounterEn/
instret_write|step|rv32imc_priv.sv|s/N.Instret = \{S.Instret\[63:32\], CsrNew\}/N.Instret[31:0] = CsrNew/
instret_alu|step|rv32imc_priv.sv|s/if \(~S.Inhibit\[2\]\)/if (~S.Inhibit[2] \& (Sys + Csr + Load + Store != 0))/
tvec_mode|step|rv32imc_priv.sv|s/\{CsrNew\[31:2\], 2'b00\}/{CsrNew[31:1], 1'b0}/
inhibit_time|step|rv32imc_priv.sv|s/CsrNew\[6:0\] & 7'h7D/CsrNew[6:0]/
read_only|step|rv32imc_priv.sv|s/ & ~\(WriteReq & Adr\[11:10\] == 2'b11\)//
tw_machine|step|rv32imc_priv.sv|s/WfiInstr & S.TW & S.Priv == U/WfiInstr \& S.TW/
store_cause|step|rv32imc_priv.sv|s/Store \? 5'd7 : 5'd5/Store ? 5'd5 : 5'd7/
fetch_tval|step|rv32imc_priv.sv|s/FetchFault \? FetchFaultAdr/FetchFault ? PC/
minstreth_inc|step|rv32imc_priv.sv|s/N.Instret = \{CsrNew, S.Instret\[31:0\]\}/N.Instret = {CsrNew, S.Instret[31:0] + {31'b0, ~S.Inhibit[2]}}/
mip_seip|step|rv32imc_priv.sv|s/CsrVal\[3\]\} = IP;/CsrVal[3], CsrVal[9]} = {IP, IP[2]};/
half_align|access|rv32imc_spec.sv|s/\(MemSize == 2'b01 & MemAdr\[0\]\) . //
lb_sign|access|rv32imc_spec.sv|s/\{24\{LoadShift\[7\]\}\}/{24{LoadShift[6]}}/
store_half|access|rv32imc_spec.sv|s/4'b0011 << MemAdr/4'b0001 << MemAdr/
fault_second|fetch|rv32imc_spec.sv|s/ . \(~Compressed & ~InRange\(PC \+ 32'd2, P.IROM_BASE, P.IROM_RANGE\)\)//
fault_adr|fetch|rv32imc_spec.sv|s/P.IROM_RANGE\) \? PC \+ 32'd2 : PC;/P.IROM_RANGE) ? PC : PC;/
LIST
