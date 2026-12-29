#!/usr/bin/env bash
# small.sh: modules and Yosys maps that stand for RTL and that no other step runs beside it
# usage: small.sh --steps | small.sh <FPU's sources> <units' sources> <units' output> <Sail's sources> <MMU's sources> <output directory> <coreall's sources>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --steps ]; then
  printf "small: %s\n" "fregfile_any.sv beside fregfile_model.sv" "pmp_lines.sv beside any function of block and privilege" "tick.v beside a flip-flop with an enable" \
    "pma_stubs.sv beside pmpchecker.sv and any answer of a TLB" "fma.sv has no state" "uf.v with the real operators" "uf.v with the real operators (bitwuzla)" \
    "the core uses the operands that int_equiv.sv assumes" "both operands assumed for every instruction fail"
  printf "certificate small: %s\n" "fregfile_any.sv beside fregfile_model.sv" "pmp_lines.sv beside any function of block and privilege" "tick.v beside a flip-flop with an enable" \
    "pma_stubs.sv beside pmpchecker.sv and any answer of a TLB" "the core uses the operands that int_equiv.sv assumes"
  exit
fi
fpu=$(realpath "$1") || exit 1
units=$(realpath "$2") || exit 1
built=$(realpath "$3") || exit 1
sail=$(realpath "$4") || exit 1
mmu=$(realpath "$5") || exit 1
mkdir -p "$6"
out=$(realpath "$6")
root=$(cd "$here/../../.." && pwd)
failed=0
step() { # name, log, command
  local name=$1 log=$2
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS small: $name"; else echo "FAIL small: $name: see $log"; failed=1; fi
}
certificate() { python3 "$here/certificate.py" "small: $1" "$out/cert/$(echo "${2%.il}" | tr / .)" "$out/$2" "${@:3}" || failed=1; }     # step, design, forms
smt() { timeout 1800 yosys-smtbmc -s bitwuzla --presat "$@"; }
read="plugin -i slang; read_slang --allow-genblk-reference -I $root/config/rv64gc -I $root/config/shared $root/src/cvw.sv $root/formal/rv32imc/core/any.sv"
head='`include "config.vh"
import cvw::*;
`include "parameter-defs.vh"
'
{ echo "$head"; cat "$here/small.sv"; } > "$out/small.sv"
prove() { # top, files, Yosys commands before the other ones
  yosys -q -p "$read $2 $out/small.sv --top $1; hierarchy -check -top $1; setundef -undriven -anyseq; prep -top $1 -flatten; $3 async2sync; chformal -lower
    setundef -undriven -anyseq; setundef -anyseq; opt -full; opt_clean; check -assert; write_rtlil $out/$1.il; dffunmap; write_smt2 -wires $out/$1.smt2" &&
  smt -t 3 "$out/$1.smt2" && smt -i -t 1 "$out/$1.smt2" && smt -c -t 4 "$out/$1.smt2"
}
step "fregfile_any.sv beside fregfile_model.sv" "$out/file.log" prove file_on "$fpu/fregfile_any.sv $fpu/fregfile_model.sv" ""
certificate "fregfile_any.sv beside fregfile_model.sv" file_on.il base:3 step:1
step "pmp_lines.sv beside any function of block and privilege" "$out/lines.log" prove lines_on "$sail/pmp_lines.sv" ""
certificate "pmp_lines.sv beside any function of block and privilege" lines_on.il base:3 step:1
sed 's/^module tlb /module tlb_stub /; s/^module pmpchecker /module pmpchecker_stub /' "$mmu/pma_stubs.sv" > "$out/stubs.sv"
step "pma_stubs.sv beside pmpchecker.sv and any answer of a TLB" "$out/stubs.log" prove stubs_on "$out/stubs.sv $(echo "$root"/src/mmu/pmp*.sv "$root"/src/generic/*.sv)" ""
certificate "pma_stubs.sv beside pmpchecker.sv and any answer of a TLB" stubs_on.il base:3 step:1
step "tick.v beside a flip-flop with an enable" "$out/tick.log" prove tick_on "" "opt_clean; select -set slow t:\$dff w:clk %co1:+[CLK] %d; select -assert-count 1 @slow; techmap -map $fpu/tick.v @slow; select -assert-count 1 t:\$ff;"
certificate "tick.v beside a flip-flop with an enable" tick_on.il base:3 step:1
stateless() {
  yosys -q -p "plugin -i slang; read_slang --best-effort-hierarchy -I $root/config/rv64gc -I $root/config/shared $root/src/cvw.sv $(echo "$root"/src/generic/*.sv "$root"/src/generic/flop/*.sv) $root/src/fpu/fma/*.sv $out/fma_top.sv --top fma_top
    hierarchy -check -top fma_top; prep -top fma_top -flatten; select -assert-min 100 t:*; select -assert-none t:\$*ff* t:\$*dlatch* t:\$mem*"
}
{ echo "$head"
  sed -n '/^module fma /,/^);/p' "$root/src/fpu/fma/fma.sv" | sed '1s/.*/module fma_top (/'
  echo "  fma #(P) fma(.*);
endmodule"; } > "$out/fma_top.sv"
step "fma.sv has no state" "$out/fma.log" stateless
# every kind of *, / and % that the units replace: with the real operators in the cells of uf.v, the result is that of the operator
operators() {
  python3 "$here/operators.py" "$built" > "$out/operators.txt" || return 1
  [ -s "$out/operators.txt" ] || return 1
  sed 's/(\* smtlib2_module \*)//; s/(\* smtlib2_comb_expr = "(f_[a-z]*[0-9]* A B)" \*)//' "$units/uf_cells.v" |
    awk '/^module uf_s/ { op = /div/ ? "$signed(A) / $signed(B)" : "$signed(A) % $signed(B)" } /^module uf_(mul|div|mod)/ { op = /mul/ ? "A * B" : /div/ ? "A / B" : "A % B" } /^endmodule/ { print "  assign Y = " op ";" } { print }' > "$out/real_cells.v"
  local kind wide sa sb a b y n=0 bad=0
  : > "$out/second.txt"
  while read -r kind wide sa sb a b y; do
    n=$((n + 1))
    local op="*" signed="" defs=""
    [ "$kind" = div ] && op=/
    [ "$kind" = mod ] && op=%
    [ "$sa$sb" = 11 ] && signed=signed
    [ "$wide" = 1 ] && defs="-D UF_WIDE=1"
    echo "module uf_on (input $signed [$((a - 1)):0] A, input $signed [$((b - 1)):0] B);
  (* keep *) wire $signed [$((y - 1)):0] Mapped, Real;
  (* keep *) wire $signed [$((a - 1)):0] A2 = A;
  assign Mapped = A $op B;
  assign Real = A2 $op B;
  always @* if (B != 0 | \"$op\" == \"*\") assert (Mapped == Real);
endmodule" > "$out/uf$n.v"
    # the first operator is mapped, the second one stays
    yosys -q -p "read_verilog -formal $out/uf$n.v; proc; opt_clean; select -set first w:Mapped %ci1 t:\$$kind %i; select -assert-count 1 @first; techmap $defs -map $units/uf.v @first
      read_verilog -overwrite $out/real_cells.v; hierarchy -check -top uf_on; select -assert-count 1 uf_on/t:\$$kind; flatten; opt_clean; chformal -lower; write_smt2 -wires $out/uf$n.smt2" || return 1
    echo "$kind $wide $sa $sb $a $b $y"
    # uf.v puts the operands of * in order with one comparison.  The result must be right whatever that comparison gives, so it is replaced by true and by false
    local order cases=true
    [ "$kind" = mul ] && cases="true false"
    [ "$kind" != mul ] || [ "$(grep -c "(bvugt " "$out/uf$n.smt2")" = 1 ] || { echo "no single comparison"; bad=1; }
    for order in $cases; do
      { sed "s/Bool (bvugt .*)) ; /Bool $order) ; /" "$out/uf$n.smt2"; echo "(declare-const s |uf_on_s|)(assert (not (|uf_on_a| s)))(check-sat)"; } > "$out/uf$n.$order"
      [ "$kind" != mul ] || ! grep -q "(bvugt " "$out/uf$n.$order" || { echo "the comparison is still there"; bad=1; }
      [ "$(timeout 300 z3 "$out/uf$n.$order")" = unsat ] || { echo "not proved"; bad=1; }
      echo "$kind $a $b $order $(timeout 300 bitwuzla "$out/uf$n.$order" 2>&1 | tr '\n' ' ')" >> "$out/second.txt"
    done
  done < "$out/operators.txt"
  echo "$n kinds"
  return $bad
}
step "uf.v with the real operators" "$out/uf.log" operators
# No certificate: that A * B = B * A at 304 bits, or that two dividers of 128 bits agree, is too hard for a SAT solver.  Both solvers find it by rewriting
second() { [ -s "$out/second.txt" ] && ! grep -vE ' (true|false) unsat $' "$out/second.txt" && [ "$(wc -l < "$out/second.txt")" = "$(find "$out" -maxdepth 1 -regex '.*/uf[0-9]*\.\(true\|false\)' | wc -l)" ]; }
step "uf.v with the real operators (bitwuzla)" "$out/second.log" second
# int_equiv.sv of the units: its table of classes and the conditions of its two assumptions, beside the UsesRs1 and UsesRs2 of a core's specification
uses() { # directory, core's sources, 1: with the assumptions for every instruction
  local a b extra=
  mkdir -p "$1"
  a=$(sed -n 's/^ *if (\(.*\)) *operand_a: assume (dut.dp.ForwardedSrcAE == XIn\[InstrE\[19:15\]\]);$/\1/p' "$units/int_equiv.sv")
  b=$(sed -n 's/^ *if (\(.*\)) *operand_b: assume (dut.dp.ForwardedSrcBE == XIn\[InstrE\[24:20\]\]);$/\1/p' "$units/int_equiv.sv")
  [ -n "$a" ] && [ -n "$b" ] || return 1
  [ "${3:-0}" = 0 ] || a=1 b=1
  sed -n '/^  localparam logic \[55:0\] NONE/,/^  end$/p' "$units/int_equiv.sv" > "$1/classes.svh"
  grep -q 'Class = MULDIV' "$1/classes.svh" || return 1
  { echo "$head"; echo "\`define ASSUMED_A $a"; echo "\`define ASSUMED_B $b"; cat "$here/uses.sv"; } > "$1/uses.sv"
  [ ! -f "$2/rv64gc_fpspec.sv" ] || extra=$2/rv64gc_fpspec.sv
  yosys -q -p "$read $extra $2/pmp_model.sv $2/rv64gc_spec.sv $root/src/ifu/decompress.sv $1/uses.sv --top uses_on -I $1
    hierarchy -check -top uses_on; setundef -undriven -anyseq; prep -top uses_on -flatten; async2sync; chformal -lower
    setundef -undriven -anyseq; setundef -anyseq; opt -full; opt_clean; check -assert; write_rtlil $1/uses.il; dffunmap; write_smt2 -wires $1/uses.smt2" || return 1
  if [ "${3:-0}" = 0 ]; then
    smt -t 1 "$1/uses.smt2" && smt -c -t 1 "$1/uses.smt2"
  else
    ! smt -t 1 "$1/uses.smt2" > "$1/fail.log" 2>&1 && grep "Assert failed.*thm_uses_rs" "$1/fail.log"
  fi
}
core=$(realpath "$7") || exit 1
step "the core uses the operands that int_equiv.sv assumes" "$out/uses.log" uses "$out/uses" "$core"
certificate "the core uses the operands that int_equiv.sv assumes" uses/uses.il base:1
step "both operands assumed for every instruction fail" "$out/usesall.log" uses "$out/usesall" "$core" 1
exit $failed
