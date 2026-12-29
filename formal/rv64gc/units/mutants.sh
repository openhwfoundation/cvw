#!/usr/bin/env bash
# mutants.sh: show that the proofs can fail.  Each mutant is one change to a scratch copy of the RTL.
# usage: mutants.sh <work directory> <directory of Sail exports from an earlier run> [name...]
# CAUGHT means that a solver gave a counterexample to a named assertion.  A timeout or a build error is a FAIL here.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
work=$(realpath -m "$1")
export EXPORT=$(realpath "$2") MUTANT=1
shift 2
only=" $* "
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
small=$root/formal/rv32imc/units
export LIMIT=${LIMIT:-300}
bad=0

unit() { # unit, source directory: run the steps that depend on the RTL
  out=$dir/out
  . "$here/lib.sh"
  srcs=$2
  case $1 in
    timing)
      build timing mul_equiv "-G XLEN=64" "$srcs/generic/flop/flopenrc.sv" "$srcs/mdu/mul.sv" "$small/mul_equiv.sv" || return
      step timing step1_load uf_bitwuzla ind
      step timing step2_stall uf_bitwuzla ind step1_load
      step timing step3_terms bitwuzla ind step1_load step2_stall
      step timing step4_thm bitwuzla ind step1_load step2_stall step3_terms ;;
    case*)
      build case mul_case "-G XLEN=64 -G CASE=${1#case}" "$srcs/generic/flop/flopenrc.sv" "$srcs/mdu/mul.sv" "$small/mul_product.sv" "$small/mul_ring.sv" "$small/mul_case.sv" || return
      step case step2_sum bitwuzla comb ring_expand step1_split ;;
    mdu)
      build mdu mdu_equiv "" "$srcs"/generic/flop/*.sv "$srcs/mdu/mdu.sv" "$here/mul_result.sv" "$here/mdu_equiv.sv" || return
      step mdu step1_ bitwuzla ind
      step mdu step2_ bitwuzla ind step1_ ;;
    c_*) CLASSES=${1#c_} "$here/decompress.sh" / "$out" 1 "$srcs" ;;
    div_*:*) export MUTANT_STEP=${1#*:}            # the step that must fail; the others take long
      PARTS=${1#div_}; PARTS=${PARTS%:*} "$here/idiv.sh" / "$out" "$srcs" ;;
    div_*) PARTS=${1#div_} "$here/idiv.sh" / "$out" "$srcs" ;;
    *) CLASSES=$1 "$here/int.sh" / "$out" 1 "$srcs" ;;
  esac
}

while IFS='|' read -r name unit file expr; do
  [ "$only" != "  " ] && [[ "$only" != *" $name "* ]] && continue
  dir=$work/$name
  rm -rf "$dir"
  mkdir -p "$dir"
  cp -r "$root/src" "$dir/src"
  sed -i -E "$expr" "$dir/src/$file"
  if cmp -s "$dir/src/$file" "$root/src/$file"; then echo "FAIL $name: the change does not apply"; bad=1; continue; fi
  (unit "$unit" "$dir/src") > "$dir/log" 2>&1
  broken=$(grep -rhoE "Assert failed in [^ ]+ [^ ]+" "$dir/out" --include='*.base' --include='*.step' 2> /dev/null | sed 's/.* //' | sort -u | tr '\n' ' ')
  if [ -n "$broken" ]; then echo "CAUGHT $name: counterexample to $broken"
  else echo "FAIL $name: no counterexample, see $dir/log"; bad=1; fi
  rm -rf "$dir/src"
done <<'LIST'
mul_stall|timing|mdu/mul.sv|s/(PP3Reg\(clk, reset, FlushM, )~StallM/\11'b1/
mul_mulhsu|case10|mdu/mul.sv|s/(assign MULHSU = .*)3'b010/\13'b011/
mul_mulh_const|case13|mdu/mul.sv|s/(if \(MULH\) +PP4E = \{)1'b1/\11'b0/
mul_pp|case14|mdu/mul.sv|s/PP4E = \{1'b1, ~PP/PP4E = {1'b1, PP/
mdu_mux|mdu|mdu/mdu.sv|s/3'b010: PrelimResultM = ProdM\[P.XLEN\*2-1:P.XLEN\]/3'b010: PrelimResultM = ProdM[P.XLEN-1:0]/
mdu_w|mdu|mdu/mdu.sv|s/(W64MReg\(clk, reset, FlushM, )~StallM/\11'b1/
alu_w|addiw|ieu/alu.sv|s/\{32\{FullResult\[31\]\}\}/{32{1'b0}}/
alu_slt|slt|ieu/alu.sv|s/assign LT = Asign \& ~Bsign \|/assign LT =/
sh_w_amount|shiftw|ieu/shifter.sv|s/W64 \? \{1'b0, Amt\[4:0\]\} : Amt/Amt/
sh_w_sign|shiftiw|ieu/shifter.sv|s/\{\{32\{A\[31\]\}\}, A\[31:0\]\}/{{32{A[63]}}, A[31:0]}/
sh_rotw|rotw|ieu/shifter.sv|s/\{A\[31:0\], A\[31:0\]\}, W64, RotA/{A[31:0], A[31:0]}, 1'b0, RotA/
dec_rori|rori|ieu/bmu/bmuctrl.sv|s/17'b0010011_011000\?_101/17'b0010011_0110000_101/
dec_illegal|bitimm|ieu/bmu/bmuctrl.sv|s/17'b0010011_010010\?_101/17'b0010011_01?010?_101/
dec_stall|addsub|ieu/bmu/bmuctrl.sv|s/(controlregBMU\(clk, reset, FlushE, )~StallE/\11'b1/
zba_uw|zba|ieu/bmu/bmuctrl.sv|s/(0111011_0010000_100: BMUControlsD = `BMUCTRLW'b000_0001_0000_1_0_0_)1/\10/
cnt_ctzw|ctzw|ieu/bmu/cnt.sv|s/RevA\[63:32\], \{32\{1'b1\}\}/RevA[63:32], {32{1'b0}}/
minmax_u|minmax|ieu/bmu/zbb.sv|s/ltmux\(LT, LTU, BUnsigned/ltmux(LT, LTU, 1'b0/
zbc_clmulh|clmulh|ieu/bmu/zbc.sv|s/\{RevA\[P.XLEN-2:0\], \{1'b0\}\}, RevA, A/RevA, RevA, A/
xperm4_range|xperm4|ieu/kmu/zbkx.sv|s/B\[i\+:4\], 2'b0/B[i+:3], 2'b0/
aes_ks1i_round|aeskey|ieu/aes/aes64ks1i.sv|s/round == 4'b1010/round == 4'b1001/
aes_dec_select|aesdec|ieu/bmu/bmuctrl.sv|s/(0011101_000: BMUControlsD = `BMUCTRLW'b000_0111_0)1/\10/
sha256_sign|sha256|ieu/kmu/zknh64.sv|s/\{32\{sha256_32\[31\]\}\}/{32{1'b0}}/
sha512_rot|sha512g|ieu/sha/sha512_64.sv|s/\{A\[18:0\], A\[63:19\]\}/{A[17:0], A[63:18]}/
packw_sign|pack|ieu/kmu/packer.sv|s/highhalfw\[15\]/highhalfw[14]/
czero_swap|czero|ieu/alu.sv|s/2'b10:   ZeroCondMaskInvB = \{P.XLEN\{BZero\}\}/2'b10:   ZeroCondMaskInvB = {P.XLEN{~BZero}}/
cmp_lhu|c_loadz|ifu/decompress.sv|s/3'b101, rdp, 7'b0000011\}; ( *\/\/ c.lhu)/3'b001, rdp, 7'b0000011}; \1/
cmp_sdsp|c_stored|ifu/decompress.sv|s/immCSSD\[4:0\], 7'b0100011/immCSS[4:0], 7'b0100011/
cmp_srai|c_shiftr|ifu/decompress.sv|s/6'b010000, immSH, rds1p/6'b000000, immSH, rds1p/
cmp_lui_zero|c_lui|ifu/decompress.sv|s/else if \(immCILUI\[5:0\] != 0\)/else if (1'b1)/
cmp_addiw_zero|c_caddiw|ifu/decompress.sv|s/else if \(rds1 != 5'b0\)( *LInstrD = .*c.addiw)/else if (1'b1)\1/
cmp_zextw|c_zextw|ifu/decompress.sv|s/7'b0000100, 5'b00000, rds1p, 3'b000, rds1p, 7'b0111011/7'b0000000, 5'b00000, rds1p, 3'b000, rds1p, 7'b0111011/
cmp_jalr|c_jumpr|ifu/decompress.sv|s/rds1, 3'b000, 5'b00001, 7'b1100111/rds1, 3'b000, 5'b00000, 7'b1100111/
div_table|div_digit|fpu/fdivsqrt/fdivsqrtuslc4cmp.sv|s/mks0\[0\] = -4/mks0[0] = -9/
div_cycles|div_start|fpu/fdivsqrt/fdivsqrtcycles.sv|s/\(ResultBitsE - 1\)\/\(P.RK\) \+ 1/ResultBitsE\/(P.RK)/
div_remshift|div_start|fpu/fdivsqrt/fdivsqrtpreproc.sv|s/P.INTDIVb - \(P.XLEN - 1\)\)/P.INTDIVb - P.XLEN)/
div_sign|div_divide|fpu/fdivsqrt/fdivsqrtpreproc.sv|s/(assign AsE = AE\[P.XLEN-1\]) \& SignedDivE/\1/
div_early|div_divide|fpu/fdivsqrt/fdivsqrtfsm.sv|s/step == 1 \| WZeroE/step == 2 | WZeroE/
div_zero|div_divide:thm_result|fpu/fdivsqrt/fdivsqrtpostproc.sv|s/IntDivResultM = \{\(P.XLEN\)\{1'b1\}\}/IntDivResultM = '0/
div_word|div_divide:thm_result|fpu/fdivsqrt/fdivsqrtpostproc.sv|s/\{\(P.XLEN-32\)\{IntDivResultM\[31\]\}\}/{(P.XLEN-32){1'b0}}/
div_remsign|div_divide:thm_result|fpu/fdivsqrt/fdivsqrtpostproc.sv|s/AsM \^ \(BsM \& ~RemOpM\)/AsM ^ BsM/
div_flush|div_divide:time_|fpu/fdivsqrt/fdivsqrtfsm.sv|s/if \(reset \| FlushE \& ~StallM\)/if (reset)/
fpu_stallw|div_fpu|fpu/fpu.sv|s/(MWRegIntDivRes\(clk, reset, FlushW, )~StallW/\11'b1/
fpu_opctrl|div_fpu|fpu/fctrl.sv|s/(DECtrlReg3\(clk, reset, FlushE, )~StallE/\11'b1/
hzu_busy|div_fpu|hazard/hazard.sv|s/\(DivBusyE \| FDivBusyE\) \& ~FlushECause/DivBusyE \& ~FlushECause/
LIST
exit $bad
