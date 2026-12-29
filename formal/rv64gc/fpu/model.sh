#!/usr/bin/env bash
# model.sh: prove that src/fpu/fpu.sv in the pipeline does what fpu_model.sv allows, and that fregfile_model.sv is the register file
# usage: model.sh <output directory> [src directory]
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
. "$(dirname "$0")/lib.sh"
mkdir -p "$1"
out=$(realpath "$1")
src=$(realpath "${2:-$root/src}")

[ -n "${ONLY2:-}" ] || {
mkdir -p "$out/fregfile"
if [ -n "${ONLY1:-}" ]; then :        # only the model, for mutants.sh
elif yosys -q -l "$out/fregfile/build.log" -m slang -p "
  read_slang --top fregfile_equiv $src/fpu/fregfile.sv $here/fregfile_model.sv $here/fregfile_equiv.sv
  prep -top fregfile_equiv -flatten
  memory_map; chformal -lower; clk2fflogic
  setundef -undriven -anyseq; setundef -anyseq
  opt -full
  setundef -undriven -anyseq; setundef -anyseq; opt_clean
  write_rtlil $out/fregfile/design.il
  dffunmap
  write_smt2 -wires $out/fregfile/design.smt2" > "$out/fregfile/build.out" 2>&1; then
  induction fregfile 2 bitwuzla,certificate
  covers fregfile 12
else report 1 "fregfile build" "$out/fregfile/build.out"; fi

# the model has the name of the RTL module, because it takes its place in the core proof
sed 's/^module fpu /module fpu_model /' "$here/fpu_model.sv" > "$out/fpu_model_renamed.sv"
if build model model_equiv "" "$src" $(rtl "$src") "$out/fpu_model_renamed.sv" "$here/model_equiv.sv"; then
  induction model 1 bitwuzla,yices,certificate
  covers model 16
fi
}

[ -z "${ONLY1:-}" ] || exit $failed

# version 2, with the FP instructions
sed 's/^module fpu /module fpu_model /' "$here/fpu_model2.sv" > "$out/fpu_model2_renamed.sv"
if build model2 model2_equiv "" "$src" $(rtl "$src") "$here/fp_class.sv" "$out/fpu_model2_renamed.sv" "$here/model2_equiv.sv"; then
  induction model2 1 "${SOLVERS:-bitwuzla,certificate}"
  covers model2 16
fi
exit $failed
