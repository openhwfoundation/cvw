#!/usr/bin/env bash
# models.sh: check the small models of the core proof: mul_model.sv, unit_models.sv, bpred_models.sv and BPRedirectD = 0
# usage: models.sh --steps | models.sh <directory of the core's sources> <output directory>
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
steps=("model: BPRedirectD is 0 with the predictor of rv64gc" "model: every output of the unit and predictor models is free in every cycle"
  "model: mul.sv build" "model: mul.sv first cycles" "model: mul.sv induction" "model: mul.sv covers" "model: a mul.sv that does not hold its product fails")
if [ "${1:-}" = --steps ]; then printf '%s\n' "${steps[@]}"; for i in 0 3 4; do echo "certificate ${steps[$i]}"; done; exit; fi
core=$(realpath "$1") || exit 1
mkdir -p "$2"
out=$(realpath "$2")
rm -rf "${out:?}"/*
root=$(cd "$here/../../.." && pwd)
failed=0
step() { # number of the step, log, command
  local name=${steps[$1]} log=$out/$2
  shift 2
  if "$@" > "$log" 2>&1; then echo "PASS $name"; else echo "FAIL $name: see $log"; failed=1; fi
}
read="plugin -i slang; read_slang --allow-genblk-reference -I ${CONFIG:-$root/config/rv64gc} -I $root/config/shared"
flops=$(echo "$root"/src/generic/*.sv "$root"/src/generic/flop/*.sv)

redirect() {   # its cone is a constant, so no solver run is needed
  yosys -q -p "$read --top bpred_zero $root/src/cvw.sv $root/src/ifu/bpred/*.sv $flops $(echo "$root"/src/generic/mem/*.sv) $here/bpred_zero.sv
    hierarchy -check -top bpred_zero; prep -top bpred_zero -flatten; write_rtlil $out/redirect.il; sat -prove BPRedirectD 0 -verify"
}
free() {
  yosys -q -p "$read --top free_outputs $root/src/cvw.sv $core/any.sv $core/unit_models.sv $core/bpred_models.sv $here/free_outputs.sv
    hierarchy -check -top free_outputs; setundef -undriven -anyseq; prep -top free_outputs -flatten; write_json $out/free.json" &&
  python3 "$here/free.py" "$out/free.json" "$root/src" "$core/unit_models.sv" "$core/bpred_models.sv"
}
mul() { # mul.sv, output name
  sed 's/^module mul /module mul_only /' "$core/mul_model.sv" > "$out/mul_only.sv"
  grep -q '^module mul_only ' "$out/mul_only.sv" || return 1
  yosys -q -p "$read --top mul_refine $1 $out/mul_only.sv $core/any.sv $flops $here/mul_refine.sv
    hierarchy -check -top mul_refine; setundef -undriven -anyseq; prep -top mul_refine -flatten; async2sync; chformal -lower
    setundef -anyseq; opt -full; setundef -undriven -anyseq; setundef -anyseq; opt_clean; check -assert; write_rtlil $out/$2.il; dffunmap; write_smt2 -wires $out/$2.smt2"
}
smt() { timeout 3600 yosys-smtbmc -s bitwuzla --presat "$@"; }
mutant() { # the partial product PP2 moves on while M stalls
  sed '/PP2Reg/s/~StallM/1'"'"'b1/' "$root/src/mdu/mul.sv" > "$out/mul_mutant.sv"
  ! cmp -s "$out/mul_mutant.sv" "$root/src/mdu/mul.sv" && mul "$out/mul_mutant.sv" mutant || return 1
  smt -t 5 "$out/mutant.smt2" > "$out/mutant.log" 2>&1
  grep 'Assert failed in mul_refine: thm_product' "$out/mutant.log"
}
certificate() { python3 "$here/certificate.py" "${steps[$1]}" "$out/cert/$2" "$out/$2.il" "${@:3}" || failed=1; }     # number of the step, design, forms
step 0 redirect redirect
certificate 0 redirect "free-no:{BPRedirectD}"
step 1 free free
step 2 build mul "$root/src/mdu/mul.sv" mul
step 3 base smt -t 5 "$out/mul.smt2"
step 4 induction smt -i -t 1 "$out/mul.smt2"
certificate 3 mul base:5
certificate 4 mul step:1
step 5 cover smt -c -t 5 "$out/mul.smt2"
step 6 mutant mutant
exit $failed
