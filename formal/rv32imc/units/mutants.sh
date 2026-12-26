#!/usr/bin/env bash
# mutants.sh: show that the proofs can fail.  Each mutant is one change to a scratch copy of the RTL.
# usage: mutants.sh <work directory> <output directory of an earlier sail.sh or check.sh run> [name...]
# CAUGHT means that a solver gave a counterexample to a named assertion.  A timeout or a build error is a FAIL here.
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
work=$(realpath -m "$1")
export EXPORT=$(realpath "$2")
shift 2
only=" $* "
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../../.." && pwd)
export LIMIT=${LIMIT:-200}
bad=0

unit() { # unit, source directory: run the steps that depend on the RTL
  out=$dir/out
  . "$here/lib.sh"
  srcs=$2
  local g=$srcs/generic
  case $1 in
    mul)
      build mul mul_equiv "" "$g/flop/flopenrc.sv" "$srcs/mdu/mul.sv" "$here/mul_equiv.sv" || return
      ladder mul step1_load:uf_bitwuzla step2_stall:uf_bitwuzla step3_terms:bitwuzla step4_thm:bitwuzla ;;
    case*)
      build case mul_case "-G CASE=${1#case}" "$g/flop/flopenrc.sv" "$srcs/mdu/mul.sv" "$here/mul_product.sv" "$here/mul_ring.sv" "$here/mul_case.sv" || return
      ladder case ring_expand:lemma step1_split:yices step2_sum:bitwuzla step3_thm:bitwuzla ;;
    div)
      build div div_equiv "" "$g/flop/flopen.sv" "$g/mux.sv" "$g/neg.sv" "$g/adder.sv" "$srcs/mdu/divstep.sv" "$srcs/mdu/div.sv" \
        "$here/mdu_result.sv" "$here/mul_product.sv" "$here/div_ghost.sv" "$here/div_equiv.sv" || return
      ladder div inv_:bitwuzla sign_:bitwuzla thm_busy:bitwuzla thm_ends:bitwuzla ;;
    *) CLASSES=$1 "$here/sail.sh" "$out" / 1 "$srcs" ;;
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
mul_stall|mul|mdu/mul.sv|s/(PP3Reg\(clk, reset, FlushM, )~StallM/\11'b1/
mul_mulhsu|case10|mdu/mul.sv|s/(assign MULHSU = .*)3'b010/\13'b011/
mul_mulh_const|case13|mdu/mul.sv|s/(if \(MULH\) +PP4E = \{)1'b1/\11'b0/
mul_pp|case14|mdu/mul.sv|s/PP4E = \{1'b1, ~PP/PP4E = {1'b1, PP/
div_sign|div|mdu/div.sv|s/assign NegQE = SignDE \^ SignXE/assign NegQE = SignDE/
div_zero|div|mdu/div.sv|s/\{Div0E, SignXE\}, XInitE/{1'b0, SignXE}, XInitE/
div_steps|div|mdu/div.sv|s/step <= 1;/step <= 2;/
div_flush|div|mdu/div.sv|s/if \(reset \| FlushE & ~StallM\)/if (reset | FlushE)/
div_long|div|mdu/div.sv|s/if \(step\[STEPBITS\] /if (step[STEPBITS] \& step[0] /
div_borrow|div|mdu/divstep.sv|s/\{1'b1, DAbsB\}/{1'b0, DAbsB}/
c_lwsp_imm|load|ifu/decompress.sv|s/(immCILSP = \{4'b0000, )instr16\[3:2\]/\1instr16[2], instr16[3]/
c_lwsp_x0|load|ifu/decompress.sv|s/5'b10010: if \(rds1 != 5'b0\)/5'b10010: if (1'b1)/
c_srli_shamt|shiftr|ifu/decompress.sv|0,/P.XLEN > 32 \| ~immSH\[5\]/s/P.XLEN > 32 \| ~immSH\[5\]/1'b1/
c_addi16sp|li|ifu/decompress.sv|s/instr16\[4:3\], instr16\[5\], instr16\[2\], instr16\[6\]/instr16[4:3], instr16[5], instr16[6], instr16[2]/
c_lui_zero|lui|ifu/decompress.sv|s/else if \(immCILUI\[5:0\] != 0\)/else if (1'b1)/
c_jalr_link|jalr|ifu/decompress.sv|s/12'b0, rds1, 3'b000, 5'b00001/12'b0, rds1, 3'b000, 5'b00000/
c_beqz_imm|branch|ifu/decompress.sv|s/instr16\[11:10\], instr16\[4:3\], instr16\[12\]\}/instr16[11:10], instr16[4:3], 1'b0}/
c_xor_or|subxor|ifu/decompress.sv|s/(2'b01\) +LInstrD = \{1'b1, 7'b0000000, rs2p, rds1p, )3'b100/\13'b110/
c_ld_legal|mem64|ifu/decompress.sv|s/(5'b10011: )if \(P.XLEN == 32\)/\1if (P.XLEN == 64)/
c_xtval|mem64|ifu/decompress.sv|s/LInstrD = \{1'b0, 16'b0, instr16\}/LInstrD = {1'b0, 32'b0}/
LIST
exit $bad
